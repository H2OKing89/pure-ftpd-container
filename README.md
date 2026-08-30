# Pure-FTPd container

Minimal Pure-FTPd container image with PureDB authentication and explicit TLS.
It builds Pure-FTPd directly from upstream source instead of inheriting from
another third-party image.

## Scope

This is intentionally smaller than `crazymax/pure-ftpd` and is not a drop-in
replacement for every feature of that image.

Supported here:

- PureDB virtual users
- Explicit TLS, with a caller-selected enforcement mode
- IPv4 and a fixed passive port range
- Automatic PureDB rebuild from the persisted password file at startup
- Syslog output on the container's standard output
- Additional Pure-FTPd flags passed as container command arguments

Not currently included:

- MySQL, PostgreSQL, LDAP, PAM, or anonymous authentication
- Automatic public-IP discovery
- `pure-uploadscript`
- Multi-platform publishing
- An init framework such as s6

Add one of these only when there is a concrete consumer for it. In particular,
the database clients and s6 stack from `crazymax/pure-ftpd` are unnecessary for
the current PureDB-only service.

## Build and test

Run the build from the repository root:

```sh
./build.sh
```

Building the image does not restart the service. The Dockerfile pins Pure-FTPd
`1.0.54`, verifies the upstream source archive with SHA-256, and refreshes
Alpine `3.22` packages through `docker build --pull`.

Run the end-to-end smoke test after changing the Dockerfile or entrypoint:

```sh
./smoke-test.sh
```

The test builds the image, verifies its runtime account and license, checks
fail-closed startup, and creates temporary PureDB and TLS data. It then uploads
and downloads a file over FTPS, compares the result, and verifies that the user
cannot escape its chroot. It does not touch persistent application data.

## Runtime data

The `/data` mount contains:

| File | Purpose |
| --- | --- |
| `pureftpd.passwd` | Canonical PureDB user records; back this up |
| `pureftpd.pdb` | Generated database; rebuilt atomically at every start |
| `pureftpd.pem` | Optional TLS private key and certificate in one PEM file |

The container refuses to start when `pureftpd.passwd` is empty, or when TLS is
enabled and `pureftpd.pem` is missing or invalid.

## Initial setup

Create the first virtual user before starting the service. Match its UID and
GID to the owner of the host directory that will store FTP files:

```sh
mkdir -p ./ftp-data
FTP_UID="$(stat -c %u ./ftp-data)"
FTP_GID="$(stat -c %g ./ftp-data)"
docker run --rm -it \
  --volume "$(pwd)/data:/data" \
  --entrypoint pure-pw \
  local/pure-ftpd:1.0.54-alpine3.22 \
  useradd ftpuser -f /data/pureftpd.passwd \
  -u "${FTP_UID}" -g "${FTP_GID}" -d /home/ftpuser
```

The `-d` form chroots the account to its home and is recommended. To add or
change users later, run `pure-pw` in the same way against
`/data/pureftpd.passwd`, then restart the service so the database is rebuilt.

## Optional TLS

TLS is disabled by default. Without TLS, FTP credentials and file contents are
sent in cleartext, so the default is appropriate only on a trusted network.
To enable explicit TLS, create a combined private key and certificate file.
Keep the temporary key and certificate out of source control:

```sh
CONFIG_DIR="${CONFIG_DIR:-./data}"
mkdir -p "${CONFIG_DIR}"
openssl req -x509 -nodes -newkey rsa:3072 -sha256 -days 365 \
  -subj "/CN=ftp.example.com" \
  -keyout "${CONFIG_DIR}/pureftpd.key" \
  -out "${CONFIG_DIR}/pureftpd.crt"
cat "${CONFIG_DIR}/pureftpd.key" "${CONFIG_DIR}/pureftpd.crt" \
  > "${CONFIG_DIR}/pureftpd.pem"
rm "${CONFIG_DIR}/pureftpd.key" "${CONFIG_DIR}/pureftpd.crt"
chmod 0600 "${CONFIG_DIR}/pureftpd.pem"
```

Then set `TLS_MODE=3` to require encrypted control and data connections, or use
mode `1` or `2` for the compatibility behaviors described below.

## Run

Set `PASSIVE_IP` to the public IP address or DNS name clients use to reach the
server. The control and entire passive range must be forwarded and published:

```sh
docker run --detach \
  --name pure-ftpd \
  --restart unless-stopped \
  --publish 2100:2100 \
  --publish 30000-30009:30000-30009 \
  --env PASSIVE_IP=ftp.example.com \
  --env TLS_MODE=0 \
  --volume "$(pwd)/data:/data" \
  --volume "$(pwd)/ftp-data:/home/ftpuser" \
  local/pure-ftpd:1.0.54-alpine3.22
```

Do not change the passive range in only one place: the environment value,
Docker port mapping, router forwarding, and firewall rule must agree.

The repository also includes a generic Compose example. Set the advertised
address and start it from the repository root:

```sh
export PASSIVE_IP=ftp.example.com
docker compose --file compose.example.yml up --detach --build
```

The example expects the password file under `./data` and mounts `./ftp-data`
as the `ftpuser` home directory. A certificate is required only when
`TLS_MODE` is not `0`.

## Unraid

The repository includes a DockerMan template at `unraid/pure-ftpd.xml`. Before
applying it, open the Unraid terminal and create the persistent directories,
and initial virtual user:

```sh
CONFIG_DIR=/mnt/user/appdata/pure-ftpd
FTP_DIR=/mnt/user/pure-ftpd
mkdir -p "${CONFIG_DIR}" "${FTP_DIR}"

FTP_UID="$(stat -c %u "${FTP_DIR}")"
FTP_GID="$(stat -c %g "${FTP_DIR}")"
docker run --rm -it \
  --volume "${CONFIG_DIR}:/data" \
  --entrypoint pure-pw \
  ghcr.io/h2oking89/pure-ftpd-container:latest \
  useradd ftpuser -f /data/pureftpd.passwd \
  -u "${FTP_UID}" -g "${FTP_GID}" -d /home/ftpuser
```

Set template `PASSIVE_IP` to the address used by FTP clients. The template maps
`/mnt/user/pure-ftpd` to `/home/ftpuser` and sets `MIN_UID=99` for Unraid's
standard `nobody:users` ownership. If different host paths or user IDs are
used, update those template values together. To enable TLS, use the optional
TLS instructions above with `CONFIG_DIR=/mnt/user/appdata/pure-ftpd`, then
change the template's TLS mode.

DockerMan saves an installed container's private template under
`/boot/config/plugins/dockerMan/templates-user`. Those files include local
paths, addresses, and networks and should not be committed as public templates.

## Configuration

| Variable | Default | Meaning |
| --- | --- | --- |
| `FTP_PORT` | `2100` | FTP control port inside the container |
| `PASSIVE_PORT_RANGE` | `30000:30009` | Inclusive passive data port range |
| `PASSIVE_IP` | unset | Public address advertised to clients behind NAT |
| `TLS_MODE` | `0` | `0` off, `1` optional TLS, `2` TLS login required, `3` encrypted control and data required |
| `MIN_UID` | `100` | Reject virtual users with a UID below this value |
| `MAX_CLIENTS` | `5` | Maximum simultaneous clients |
| `MAX_CLIENTS_PER_IP` | `5` | Maximum simultaneous clients per source IP |
| `PURE_PASSWDFILE` | `/data/pureftpd.passwd` | Persisted PureDB source file |
| `PURE_DBFILE` | `/data/pureftpd.pdb` | Generated PureDB database |
| `PURE_CERTFILE` | `/data/pureftpd.pem` | Combined TLS private key and certificate |

`TLS_MODE=3` is recommended for connections outside a trusted network. The
default is `0` for clients that do not support TLS.
All authenticated users are chrooted by the server, including records that
were created without the `pure-pw -d` option.

Extra Pure-FTPd options can be appended after the image name. For example:

```sh
docker run ... local/pure-ftpd:1.0.54-alpine3.22 \
  --maxidletime 10 --limitrecursion 10000:3
```

## Maintenance

For a new Pure-FTPd release:

1. Read the upstream release notes, especially authentication and TLS changes.
2. Update `PUREFTPD_VERSION` and `PUREFTPD_SHA256` in the Dockerfile.
3. Update the image tag in `build.sh`, `smoke-test.sh`, this README, and the
  deployment configuration.
4. Run `shellcheck entrypoint.sh build.sh smoke-test.sh`.
5. Run `./smoke-test.sh`.
6. Recreate the service, confirm an FTPS upload and restore, then retain the
   previous image tag until the new build has run successfully.

Also rebuild regularly without changing the Pure-FTPd version so `--pull`
incorporates Alpine security updates. Back up the `/data` volume and FTP user
home directories; do not treat the generated image or `pureftpd.pdb` as the
only copy.

## Automation

The CI workflow runs ShellCheck, validates the Compose example, builds the
image, and performs the full FTPS integration test on pushes and pull requests.

Renovate monitors Alpine, pinned GitHub Actions, the curl test image, and
Pure-FTPd releases. A Pure-FTPd version pull request still requires manually
updating `PUREFTPD_SHA256` from the downloaded upstream archive; the image build
will fail closed until the checksum matches.

Tags beginning with `v` publish a Linux AMD64 image to this repository's GHCR
namespace. For example, `v1.0.54-alpine3.22` publishes both
`1.0.54-alpine3.22` and `latest`. Published images include BuildKit provenance
and an SBOM. Configure the resulting GHCR package visibility in the repository
or organization settings if it should be publicly pullable.

To publish the Unraid template in Community Applications:

1. Publish a version tag and verify that the GHCR `latest` image is public.
2. Keep `unraid/pure-ftpd.xml` available from the `main` branch.
3. Enable two-factor authentication on the GitHub account that owns the image
  and template repository.
4. Submit the template repository through the Community Applications maintainer
  form linked from the Unraid application policies.
5. After review, check **Apps > Statistics > Template Errors** if the listing
  does not appear.
