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
  if ! grep -qs ^CLUSTER_KEY= "$HERE/run/env"; then # none yet, or from the version before encryption
    for v in CLUSTER_KEY BACKUP_KEY BACKUP_S3_SECRET APP_PASSWORD; do echo "$v=$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"; done >"$HERE/run/env"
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
$(cat "$HERE/run/env")
AFTER_CREATE=/after-create.sh
C
    [ "${BACKUPS:-on}" = off ] || cat >>"$HERE/run/site-$s.conf" <<C
BACKUP_TO=s3://backups/main
BACKUP_S3_ENDPOINT=10.77.100.31
BACKUP_S3_KEY=pgha
BACKUP_S3_CA=/public/store.crt
BACKUP_KEEP_DAYS=14
BACKUP_AT=02:00
BACKUP_QUEUE_GB=${BACKUP_QUEUE_GB:-8}
C
  done
}
# What the clients and the storage need: the cluster's CA certificate, and a certificate for the storage.
write_public() {
  mkdir -p "$HERE/run/public" "$HERE/run/store"
  docker run --rm --entrypoint sh -v "$HERE/run:/run-dir" -v "$HERE/run/site-a.conf:/etc/pgha.conf:ro" pg-anywhere-pat/node -c '
    cd /run-dir; pgha ca >public/ca.crt
    [ -f store/public.crt ] || openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 365 -subj /CN=store \
      -addext subjectAltName=IP:10.77.100.31 -keyout store/private.key -out store/public.crt 2>/dev/null
    cp store/public.crt public/store.crt'
}
make_bucket() {
  [ "${BACKUPS:-on}" = off ] && return
  local i; for i in $(seq 15); do
    docker run --rm --network pg-anywhere-pat_wan -e MC_HOST_store="https://pgha:$BACKUP_S3_SECRET@10.77.100.31" \
      cgr.dev/chainguard/minio-client --insecure mb -p store/backups >/dev/null 2>&1 && return; sleep 1
  done; echo "no bucket"
}
up() {
  write_conf; dc build pg-a client-a >/dev/null 2>&1 || dc build pg-a client-a; write_public
  dc up -d >/dev/null 2>&1 || dc up -d; sleep 3
  for s in a b c; do [ "$(docker inspect -f "{{.State.Running}}" "pg-anywhere-pat-pg-$s-1")" = true ] || { dc logs --tail 5 "pg-$s"; return 1; }; done
  make_bucket; wait_healthy 90 && echo "ready: leader at $(leader)"
}
case ${1:-help} in
  up) up ;;
  status) status_at a ;;
  reset) [ ! -f "$HERE/run/env" ] || dc down -v -t 2 >/dev/null 2>&1; up ;;
  wipe) dc rm -sf pg-a pg-b pg-c >/dev/null 2>&1; docker volume rm pg-anywhere-pat_pg-a pg-anywhere-pat_pg-b pg-anywhere-pat_pg-c >/dev/null; up ;;
  down) dc down -v --remove-orphans ;;
  *) sed -n '2,/^set/{/^set/d;s/^# \{0,1\}//;p;}' "$0" ;;
esac
