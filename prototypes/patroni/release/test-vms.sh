#!/usr/bin/env bash
# Installs the package as its README says, on four simulated servers without internet access, and breaks a few things:
#   release/test-vms.sh <package.tar.gz> [<package of a newer version>]
# Each server is a container with its own systemd and its own Docker or Podman. They share the kernel of this machine, so
# this can't show a problem with SELinux, a firewall or a real Red Hat kernel.
set -euo pipefail
PACKAGE=$(realpath "$1"); NEWER=${2:+$(realpath "$2")}
declare -A OS=([a]=ubuntu:24.04 [b]=rockylinux/rockylinux:9 [c]=rockylinux/rockylinux:10 [d]=ubuntu:22.04)
declare -A IP=([a]=10.78.0.11 [b]=10.78.0.12 [c]=10.78.0.13 [d]=10.78.0.14)
step() { echo; echo "=== $* ($((SECONDS)) s)"; }
fail() { echo "FAIL: $*"; for s in a b c d; do echo "--- $s"; on $s pgha check || true; on $s pgha logs --tail 40 2>&1 | cut -c 1-300 || true; done; exit 1; }
on() { local s=$1; shift; docker exec -i "vm-$s" "$@"; }
sql() { on "$1" pgha psql -XAtqc "$2" </dev/null; }
each() { local s pids=() bad=0; for s in a b c d; do "$1" $s >"$T/$s.out" 2>&1 & pids+=($!); done; for s in "${pids[@]}"; do wait "$s" || bad=1; done
  for s in a b c d; do sed "s/^/$s: /" "$T/$s.out"; done; return $bad; }
T=$(mktemp -d)

node_image() {
  case ${OS[$1]} in
    ubuntu*) echo "FROM ${OS[$1]}
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -yqq --no-install-recommends systemd systemd-sysv dbus docker.io iptables iproute2 ca-certificates && systemctl enable docker" ;;
    *) echo "FROM ${OS[$1]}
RUN dnf install -yq systemd podman iproute procps-ng tar gzip" ;;
  esac | docker build -q -t "vm-$1" - >/dev/null
}
boot() {
  node_image "$1"
  docker run -d --name "vm-$1" --hostname "site-$1" --privileged --cgroupns private --network vms --ip "${IP[$1]}" --stop-signal SIGRTMIN+3 \
    --tmpfs /run --tmpfs /tmp -v /var/lib/docker -v /var/lib/containerd -v /var/lib/containers -v /srv -e container=docker "vm-$1" /sbin/init >/dev/null
}
install() { # server, package
  on "$1" mkdir -p /root/package; on "$1" tar xz -C /root/package <"$2"
  on "$1" bash -c "cd /root/package/$(basename "$2" .tar.gz) && ./install.sh"
}
install_first() { install "$1" "$PACKAGE"; }
configure() {
  on "$1" sed -i -e "s/^SITE=.*/SITE=$1/" -e 's/192\.0\.2\./10.78.0./g' -e "s/^CLUSTER_KEY=.*/$CLUSTER/" -e "s/^BACKUP_KEY=.*/$BACKUP/" -e s/^POOL=off/POOL=on/ /etc/pgha.conf
}
check() { on "$1" pgha check; }
start() { on "$1" pgha start; }
wait_good() { # server to ask, seconds
  local end=$((SECONDS + $2)) out
  while [ $SECONDS -lt $end ]; do out=$(on "$1" pgha status 2>&1) && { echo "$out"; return; }; sleep 2; done
  echo "$out"; fail "not all good within $2 s"
}
leader() { local s; for s in a b c; do [ "$(sql $s "SELECT NOT pg_is_in_recovery()" 2>/dev/null)" != t ] || { echo $s; return; }; done; return 1; }
wait_ready() { local s i; for s in a b c d; do for i in $(seq 60); do on $s bash -c 'docker info || podman info' >/dev/null 2>&1 && continue 2; sleep 1; done; echo "server $s didn't boot"; on $s systemctl --no-pager status | head -30; exit 1; done; }

step "four servers without internet access"
docker network create --internal --subnet 10.78.0.0/24 vms >/dev/null
each boot; wait_ready
on a timeout 5 bash -c 'exec 3<>/dev/tcp/1.1.1.1/443' 2>/dev/null && { echo "FAIL: there is internet access"; exit 1; }

step "install"
each install_first || fail install

step "keys and config file"
keys=$(on a pgha key); CLUSTER=$(grep ^CLUSTER_KEY <<<"$keys"); BACKUP=$(grep ^BACKUP_KEY <<<"$keys")
on b pgha start && fail "it started with an empty config file"
each configure
on b sed -i s/^SITE=b/SITE=a/ /etc/pgha.conf
on b pgha start && fail "it started with the wrong SITE"
on b sed -i s/^SITE=a/SITE=b/ /etc/pgha.conf

step "check before the start"
each check || echo "(there is a problem above)"
grep -L "can be reached" "$T"/*.out | grep . && fail "check doesn't say that the others can be reached"

step "start"
begin=$SECONDS; each start || fail start
wait_good d 300; echo "all good $((SECONDS - begin)) s after the start"
[ "$(leader)" = a ] || fail "a doesn't lead"

step "check names a blocked port"
on a iptables -A OUTPUT -d "${IP[b]}" -p tcp --dport 8008 -j DROP
on a pgha check | tee "$T/blocked" || true
grep -q "site b .*can't reach port 8008\." "$T/blocked" || fail "check doesn't name the blocked port"
on a iptables -F OUTPUT; wait_good a 60 >/dev/null

step "an app's database, with a password and the certificate, from another server"
sql a "CREATE ROLE app LOGIN PASSWORD 'secret'"; sql a "CREATE DATABASE app OWNER app"
on c bash -c 'pgha ca >/srv/pgha/db/app-ca.crt && chmod 644 /srv/pgha/db/app-ca.crt'
app() { on c pgha psql "host=${IP[a]},${IP[b]},${IP[c]} port=6432 user=app password=secret dbname=app connect_timeout=2 sslmode=verify-full sslrootcert=/var/lib/postgresql/app-ca.crt" -XAtqc "$1" </dev/null; }
for i in $(seq 30); do app "SELECT 1" >/dev/null 2>&1 && break; sleep 1; done # the pool learns of new logins every few seconds
app "CREATE TABLE t AS SELECT generate_series(1, 1000) AS i"
[ "$(app "SELECT count(*) FROM t")" = 1000 ] || fail "the app's rows"; echo ok

step "power off the leader, a"
begin=$SECONDS; docker kill vm-a >/dev/null
until new=$(leader); do sleep 1; [ $((SECONDS - begin)) -lt 90 ] || fail "no new leader"; done
echo "$new leads after $((SECONDS - begin)) s"
app "INSERT INTO t VALUES (1001)"
on "$new" pgha check || true
sleep 15 # until the last report of a is too old to count
# The new leader's first tries to reach the backup storage can still go to the dead server. Until the next ones, status rightly
# says that the backups fail, but that must end by itself.
begin=$SECONDS
until ! { on "$new" pgha status || true; } | sed '1,/^PROBLEMS/d' | grep "^  backups:"; do
  [ $((SECONDS - begin)) -lt 120 ] || fail "the backups still fail with one storage server left out"; sleep 5
done
echo "backups work $((SECONDS - begin)) s later"
for i in 1 2 3; do
  for s in b c d; do
    begin=$SECONDS; on $s pgha status >"$T/one-dead" || true; took=$((SECONDS - begin))
    grep -q "site a: nothing there answers" "$T/one-dead" || { cat "$T/one-dead"; fail "status at $s doesn't report a"; }
    sed '1,/^PROBLEMS/d' "$T/one-dead" | grep -v "site a" && fail "status at $s blames more than the dead site a"
    echo "status at $s took $took s"; [ $took -le 10 ] || fail "too slow"
  done
done

step "power on a again: it must start by itself"
docker start vm-a >/dev/null; wait_good a 180

step "reboot b and then c (Podman): they must start by themselves"
for s in b c; do docker restart -t 90 vm-$s >/dev/null; sleep 5; wait_good $s 180 >/dev/null; echo "$s ok"; done

step "move the leader back, back up, restore into a copy"
[ "$(leader)" = a ] || on "$(leader)" pgha switch a >/dev/null
wait_good a 60 >/dev/null
on a pgha backup; on a pgha copy latest
[ "$(on a pgha psql -p 5433 -d app -XAtqc "SELECT count(*) FROM t" </dev/null)" = 1001 ] || fail "the copy has other rows"
on a pgha psql -d app -XAtqc "COPY (SELECT i FROM t) TO STDOUT" </dev/null | md5sum; on a pgha drop-copy

if [ -n "$NEWER" ]; then
  step "install a newer version, one server at a time, the leader last"
  for s in d c b a; do
    [ $s != a ] || { on a pgha switch b >/dev/null; wait_good a 60 >/dev/null; }
    install $s "$NEWER" | tail -n 2; on $s pgha start; sleep 5; wait_good $s 180 | tail -n 1
  done
  on a pgha check || true
fi
[ "$(app "SELECT count(*) FROM t")" = 1001 ] || fail "rows are missing"
step "PASS"
