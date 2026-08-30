FROM alpine:3.22 AS builder

# renovate: datasource=github-releases depName=jedisct1/pure-ftpd
ARG PUREFTPD_VERSION=1.0.54
ARG PUREFTPD_SHA256=91276dd2deb13f745657b3406390314518d0e14d7d55be206b68d51a6b951f44

RUN apk add --no-cache \
        autoconf \
        automake \
        build-base \
        curl \
        libsodium-dev \
        linux-headers \
        openssl-dev

WORKDIR /src
RUN curl -fsSL -o pure-ftpd.tar.gz \
        "https://github.com/jedisct1/pure-ftpd/archive/refs/tags/${PUREFTPD_VERSION}.tar.gz" \
    && echo "${PUREFTPD_SHA256}  pure-ftpd.tar.gz" | sha256sum -c - \
    && tar -xzf pure-ftpd.tar.gz --strip-components=1 \
    && rm pure-ftpd.tar.gz

RUN ./autogen.sh \
    && ./configure \
        --prefix=/usr/local \
        --sysconfdir=/etc \
        --localstatedir=/var \
        --without-capabilities \
        --without-inetd \
        --without-pam \
        --with-altlog \
        --with-brokenrealpath \
        --with-ftpwho \
        --with-puredb \
        --with-quotas \
        --with-throttling \
        --with-tls \
        --with-certfile=/data/pureftpd.pem \
    && make -j"$(getconf _NPROCESSORS_ONLN)" \
    && make install-strip DESTDIR=/out \
    && install -Dm0644 COPYING /out/usr/share/licenses/pure-ftpd/COPYING

FROM alpine:3.22

ARG PUREFTPD_VERSION=1.0.54
LABEL org.opencontainers.image.title="Pure-FTPd" \
      org.opencontainers.image.description="Minimal Pure-FTPd server with PureDB and explicit TLS" \
    org.opencontainers.image.source="https://github.com/H2OKing89/pure-ftpd-container" \
    org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.version="${PUREFTPD_VERSION}"

RUN apk add --no-cache \
        ca-certificates \
        libsodium \
        openssl \
        tzdata \
    && addgroup -S _pure-ftpd \
    && adduser -S -D -H -h /var/empty -s /sbin/nologin -G _pure-ftpd _pure-ftpd \
    && mkdir -p /data /var/empty

COPY --from=builder /out/ /
COPY LICENSE /usr/share/licenses/pure-ftpd-container/LICENSE
COPY entrypoint.sh /usr/local/bin/pure-ftpd-entrypoint

RUN chmod 0755 /usr/local/bin/pure-ftpd-entrypoint

ENV FTP_PORT=2100 \
    PASSIVE_PORT_RANGE=30000:30009 \
    TLS_MODE=0 \
    PURE_PASSWDFILE=/data/pureftpd.passwd \
    PURE_DBFILE=/data/pureftpd.pdb \
    PURE_CERTFILE=/data/pureftpd.pem

EXPOSE 2100 30000-30009
VOLUME ["/data"]
WORKDIR /data

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD port_hex="$(printf '%04X' "${FTP_PORT}")"; \
        awk -v port=":${port_hex}" \
        '$2 ~ port "$" && $4 == "0A" { found = 1 } END { exit !found }' \
        /proc/net/tcp

ENTRYPOINT ["/usr/local/bin/pure-ftpd-entrypoint"]
