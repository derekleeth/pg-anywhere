#!/usr/bin/env bash
# Installs pg-anywhere on this server from the files next to this script. It downloads nothing, and it neither starts nor
# stops anything. Run it as root on every server; run a newer package's install.sh to install that version.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=@VERSION@
die() { echo "install.sh: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "run it as root: sudo ./install.sh"
[ "$(uname -m)" = x86_64 ] || die "this package is for x86-64 processors, and this is $(uname -m)"
sha256sum --quiet -c SHA256SUMS || die "a file is damaged; download the package again"

# Docker if it works here, or else Podman. (On Red Hat, the command docker can be Podman in disguise.)
if docker info >/dev/null 2>&1 && ! docker --version | grep -qi podman; then RT=docker
elif podman info >/dev/null 2>&1; then RT=podman
elif command -v docker >/dev/null; then die "Docker is installed, but doesn't run. Try: systemctl enable --now docker"
else die "Docker or Podman must be installed first. Red Hat, Rocky, Alma: dnf install podman. Ubuntu, Debian: apt install docker.io"; fi
if [ -e /usr/bin/pgha ] && ! grep -q "^# pg-anywhere:" /usr/bin/pgha; then die "/usr/bin/pgha exists and belongs to something else"; fi

echo "loading the package into $RT; this takes a minute"
$RT load -q -i image.tar.gz >/dev/null
# A processor or system that is too old for one of the programs shows up here, not in the middle of the setup.
for part in "/usr/lib/postgresql/18/bin/postgres --version" "patroni --version" "etcd --version" "pgbackrest version" "garage --version" "caddy version" "pgdog --version"; do
  out=$($RT run --rm --pull never --network none --security-opt label=disable --entrypoint "${part%% *}" "localhost/pgha:$VERSION" "${part#* }" 2>&1) ||
    die "${part%% *} can't run on this server: ${out:-no message}"
  echo "  works here: $(head -n 1 <<<"$out" | cut -c 1-70)"
done
sed "s/@RUNTIME@/$RT/" pgha >/usr/bin/pgha.new
chmod 755 /usr/bin/pgha.new
mv /usr/bin/pgha.new /usr/bin/pgha
# Docker starts its containers after a reboot by itself. Podman needs this service for it.
[ $RT = docker ] || systemctl enable podman-restart.service >/dev/null 2>&1 ||
  echo "WARNING: podman-restart.service can't be turned on, so the bundle won't start by itself after a reboot"
if [ ! -e /etc/pgha.conf ]; then (umask 077; cp pgha.conf.example /etc/pgha.conf); fi
echo
echo "installed pgha $VERSION, with $RT"
if [ -n "$($RT ps -aq -f name='^pgha$')" ]; then echo "The bundle here still has its earlier version. To switch: pgha start"
else echo "Next: fill in /etc/pgha.conf (README.md, step 3), then: pgha check"; fi
