#!/bin/sh
set -eu

umask 077

if [ ! -s "${PURE_PASSWDFILE}" ]; then
    echo "Refusing to start: ${PURE_PASSWDFILE} is missing or empty" >&2
    exit 1
fi

database_tmp="${PURE_DBFILE}.tmp.$$"
trap 'rm -f "${database_tmp}"' EXIT HUP INT TERM
pure-pw mkdb "${database_tmp}" -f "${PURE_PASSWDFILE}"
chmod 0600 "${database_tmp}"
mv -f "${database_tmp}" "${PURE_DBFILE}"
trap - EXIT HUP INT TERM

if [ "${TLS_MODE}" != "0" ]; then
    if [ ! -s "${PURE_CERTFILE}" ]; then
        echo "Refusing to start: ${PURE_CERTFILE} is missing or empty" >&2
        exit 1
    fi
    openssl x509 -in "${PURE_CERTFILE}" -noout >/dev/null
    openssl pkey -in "${PURE_CERTFILE}" -noout >/dev/null
fi

syslogd -n -O /dev/stdout &

set -- \
    --tls "${TLS_MODE}" \
    --bind "0.0.0.0,${FTP_PORT}" \
    --ipv4only \
    --passiveportrange "${PASSIVE_PORT_RANGE}" \
    --noanonymous \
    --chrooteveryone \
    --minuid "${MIN_UID:-100}" \
    --createhomedir \
    --nochmod \
    --syslogfacility ftp \
    --maxclientsnumber "${MAX_CLIENTS:-5}" \
    --maxclientsperip "${MAX_CLIENTS_PER_IP:-5}" \
    --antiwarez \
    --customerproof \
    --dontresolve \
    --norename \
    --prohibitdotfilesread \
    --prohibitdotfileswrite \
    --login "puredb:${PURE_DBFILE}" \
    "$@"

if [ -n "${PASSIVE_IP:-}" ]; then
    set -- "$@" --forcepassiveip "${PASSIVE_IP}"
fi

exec /usr/local/sbin/pure-ftpd "$@"
