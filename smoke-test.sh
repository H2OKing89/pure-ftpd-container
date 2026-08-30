#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_DIR
readonly IMAGE_TAG="${IMAGE_TAG:-local/pure-ftpd:1.0.54-alpine3.22}"
# renovate: datasource=docker depName=curlimages/curl
readonly CURL_IMAGE="${CURL_IMAGE:-curlimages/curl:8.16.0}"

data_dir="$(mktemp -d)"
readonly data_dir
readonly container_name="pure-ftpd-smoke-$$"
readonly network_name="pure-ftpd-smoke-$$"

cleanup() {
    docker rm --force "${container_name}" >/dev/null 2>&1 || true
    docker network rm "${network_name}" >/dev/null 2>&1 || true
    rm -rf "${data_dir}"
}
trap cleanup EXIT

if [[ "${SKIP_BUILD:-0}" != "1" ]]; then
    "${SCRIPT_DIR}/build.sh"
fi

docker run --rm --entrypoint /bin/sh "${IMAGE_TAG}" -c \
    'getent passwd _pure-ftpd >/dev/null &&
     test -r /usr/share/licenses/pure-ftpd/COPYING &&
    test -r /usr/share/licenses/pure-ftpd-container/LICENSE &&
     /usr/local/sbin/pure-ftpd --help >/dev/null'

if docker run --rm "${IMAGE_TAG}" >"${data_dir}/empty-start.log" 2>&1; then
    echo "Expected startup without a password file to fail" >&2
    exit 1
fi
grep -Fq 'pureftpd.passwd is missing or empty' "${data_dir}/empty-start.log"

docker run --rm -i \
    --volume "${data_dir}:/data" \
    --entrypoint pure-pw \
    "${IMAGE_TAG}" \
    useradd smoke -f /data/pureftpd.passwd \
        -u 1000 -g 1000 -d /home/smoke \
    <<< $'smoke-test-password\nsmoke-test-password'

docker run --detach \
    --name "${container_name}" \
    --volume "${data_dir}:/data" \
    "${IMAGE_TAG}" >/dev/null

tls_disabled_ready=0
for _attempt in {1..20}; do
    if docker exec "${container_name}" nc -z 127.0.0.1 2100; then
        tls_disabled_ready=1
        break
    fi
done

if [[ "${tls_disabled_ready}" != "1" ]]; then
    docker logs "${container_name}" >&2
    exit 1
fi
docker rm --force "${container_name}" >/dev/null

docker run --rm \
    --volume "${data_dir}:/data" \
    --entrypoint /bin/sh \
    "${IMAGE_TAG}" -c \
    'openssl req -x509 -nodes -newkey rsa:2048 -sha256 -days 1 \
         -subj /CN=localhost \
         -keyout /data/pureftpd.key -out /data/pureftpd.crt >/dev/null 2>&1 &&
     cat /data/pureftpd.key /data/pureftpd.crt > /data/pureftpd.pem &&
     rm /data/pureftpd.key /data/pureftpd.crt &&
     chmod 0600 /data/pureftpd.pem'

docker network create "${network_name}" >/dev/null
docker run --detach \
    --name "${container_name}" \
    --network "${network_name}" \
    --network-alias ftp-server \
    --env PASSIVE_IP=ftp-server \
    --env TLS_MODE=3 \
    --volume "${data_dir}:/data" \
    "${IMAGE_TAG}" >/dev/null

listener_ready=0
for _attempt in {1..20}; do
    if docker exec "${container_name}" nc -z 127.0.0.1 2100; then
        listener_ready=1
        break
    fi
done

if [[ "${listener_ready}" != "1" ]]; then
    docker logs "${container_name}" >&2
    exit 1
fi

printf 'Pure-FTPd FTPS smoke test\n' >"${data_dir}/upload.txt"
docker run --rm \
    --network "${network_name}" \
    --mount "type=bind,source=${data_dir}/upload.txt,target=/tmp/upload.txt,readonly" \
    "${CURL_IMAGE}" \
    --fail --silent --show-error --ssl-reqd --insecure \
    --user 'smoke:smoke-test-password' \
    --upload-file /tmp/upload.txt \
    ftp://ftp-server:2100/upload.txt

docker run --rm \
    --network "${network_name}" \
    "${CURL_IMAGE}" \
    --fail --silent --show-error --ssl-reqd --insecure \
    --user 'smoke:smoke-test-password' \
    ftp://ftp-server:2100/upload.txt >"${data_dir}/download.txt"
cmp "${data_dir}/upload.txt" "${data_dir}/download.txt"

if docker run --rm \
    --network "${network_name}" \
    "${CURL_IMAGE}" \
    --fail --silent --show-error --ssl-reqd --insecure --path-as-is \
    --user 'smoke:smoke-test-password' \
    ftp://ftp-server:2100/../../etc/passwd >/dev/null 2>&1; then
    echo "Expected chroot escape attempt to fail" >&2
    exit 1
fi

echo "Smoke test passed for ${IMAGE_TAG}"