#!/usr/bin/env bash
# The Patroni bundle prototype: three simulated sites on this machine (README.md).
#   proto.sh up       start it; the home site is A (HOME_SITE=b for B)
#   proto.sh status   `pgha status` at site A
#   proto.sh reset    start again with empty databases
#   proto.sh down     remove the containers and their data
#   proto.sh wipe     remove the databases but not the backups, as if all three sites were lost
# BACKUPS=off leaves out the backups. TTL (20) is the seconds until a silent leader is replaced.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
write_conf() {
  mkdir -p "$HERE/run"
  if ! grep -qs ^GARAGE_RPC_SECRET= "$HERE/run/env"; then # none yet, or from an older version
    echo "BACKUP_S3_KEY=GK$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')" >"$HERE/run/env.new"
    for v in CLUSTER_KEY BACKUP_KEY BACKUP_S3_SECRET GARAGE_RPC_SECRET APP_PASSWORD; do echo "$v=$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"; done >>"$HERE/run/env.new"
    mv "$HERE/run/env.new" "$HERE/run/env"
    set -a; . "$HERE/run/env"; set +a
  fi
  for s in a b c; do
    cat >"$HERE/run/site-$s.conf" <<C
# The one file per site. Only SITE differs between sites.
SITE=$s
SITES="a@10.77.100.11 b@10.77.100.12 c@10.77.100.13"
HOME=${HOME_SITE:-a}
LAST_RESORT="c"
ALLOW=10.77.100.0/24
TTL=${TTL:-20}
$(grep -v GARAGE "$HERE/run/env")
AFTER_CREATE=/after-create.sh
C
    [ "${BACKUPS:-on}" = off ] || cat >>"$HERE/run/site-$s.conf" <<C
BACKUP_TO=s3://backups/main
BACKUP_S3_ENDPOINT=store.test
BACKUP_S3_HOSTS="a@10.77.100.31 b@10.77.100.32 d@10.77.100.34"
BACKUP_S3_REGION=garage
BACKUP_S3_CA=/public/store.crt
BACKUP_KEEP_DAYS=14
BACKUP_AT=02:00
BACKUP_QUEUE_GB=${BACKUP_QUEUE_GB:-8}
C
  done
  for s in a b d; do [ -f "$HERE/run/garage-$s.toml" ] || sed "s/THIS_SERVER/10.77.100.3$(num $s)/" "$HERE/storage/garage.toml" >"$HERE/run/garage-$s.toml"; done
}
# What the clients and the storage need: the cluster's CA certificate, and a certificate for the storage.
write_public() {
  mkdir -p "$HERE/run/public" "$HERE/run/store"
  docker run --rm --entrypoint sh -v "$HERE/run:/run-dir" -v "$HERE/run/site-a.conf:/etc/pgha.conf:ro" pg-anywhere-pat/node -c '
    cd /run-dir; pgha ca >public/ca.crt
    [ -f store/public.crt ] || openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 365 -subj /CN=store \
      -addext subjectAltName=DNS:store.test -keyout store/private.key -out store/public.crt 2>/dev/null
    cp store/public.crt public/store.crt'
}
# Joins the three Garage servers and makes the bucket. This has to be done once in the life of the storage.

make_storage() {
  [ "${BACKUPS:-on}" = off ] && return
  garage bucket info backups >/dev/null 2>&1 && return
  local s i
  for s in b d; do garage node connect "$(dc exec -T garage-$s /garage node id -q | tr -d '\r')" >/dev/null; done
  for s in a b d; do garage layout assign -z "$s" -c 100G "$(dc exec -T garage-$s /garage node id -q | cut -c1-16)" >/dev/null; done
  garage layout apply --version 1 >/dev/null
  for i in $(seq 20); do garage bucket create backups >/dev/null 2>&1 && break; sleep 1; done
  garage key import --yes -n pgha "$BACKUP_S3_KEY" "$BACKUP_S3_SECRET" >/dev/null
  garage bucket allow backups --key pgha --read --write >/dev/null || echo "no bucket"
  # Garage saves the addresses of the other servers only after a while. If all of them stop before that, they don't find
  # each other again, unless the addresses are in the configuration. It is read at the next start.
  local peers; peers=$(for s in a b d; do dc exec -T garage-$s /garage node id -q | tr -d '\r' | sed 's/.*/"&"/'; done | paste -sd,)
  for s in a b d; do sed "/^rpc_public_addr/a bootstrap_peers = [$peers]" "$HERE/run/garage-$s.toml" >"$HERE/run/new"; cat "$HERE/run/new" >"$HERE/run/garage-$s.toml"; done; rm "$HERE/run/new"
}
up() {
  write_conf; dc build pg-a client-a >/dev/null 2>&1 || dc build pg-a client-a; write_public
  dc up -d >/dev/null 2>&1 || dc up -d; sleep 3
  for s in a b c; do [ "$(docker inspect -f "{{.State.Running}}" "pg-anywhere-pat-pg-$s-1")" = true ] || { dc logs --tail 5 "pg-$s"; return 1; }; done
  make_storage; wait_healthy 90 && echo "ready: leader at $(leader)"
}
case ${1:-help} in
  up) up ;;
  status) status_at a ;;
  reset) [ ! -f "$HERE/run/env" ] || dc down -v --remove-orphans -t 2 >/dev/null 2>&1; rm -f "$HERE"/run/garage-?.toml; up ;;
  wipe) dc rm -sf pg-a pg-b pg-c >/dev/null 2>&1; docker volume rm pg-anywhere-pat_pg-a pg-anywhere-pat_pg-b pg-anywhere-pat_pg-c >/dev/null; up ;;
  down) dc down -v --remove-orphans ;;
  *) sed -n '2,/^set/{/^set/d;s/^# \{0,1\}//;p;}' "$0" ;;
esac
