#!/usr/bin/env bash
# The Patroni bundle prototype: three simulated sites on this machine (README.md).
#   proto.sh up       start it; the home site is A (HOME_SITE=b for B)
#   proto.sh status   `pgha status` at site A
#   proto.sh reset    start again with empty databases
#   proto.sh down     remove the containers and their data
#   proto.sh wipe     remove the databases but not the backups, as if all three sites were lost
# BACKUPS=off leaves out the backups, POOL=off the connection pool. ALERTS=on sends alerts to the stand-ins of alerts.sh. TTL (20) is the seconds until a silent leader is replaced.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
write_conf() {
  mkdir -p "$HERE/run"
  if ! grep -qs ^BACKUP_KEY= "$HERE/run/env" || grep -q GARAGE "$HERE/run/env"; then # none yet, or from an older version
    for v in CLUSTER_KEY BACKUP_KEY APP_PASSWORD; do echo "$v=$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"; done >"$HERE/run/env"
    set -a; . "$HERE/run/env"; set +a
  fi
  for s in a b c d; do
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
STORAGE="a@10.77.100.11 b@10.77.100.12 d@10.77.100.14"
BACKUP_KEEP_DAYS=14
BACKUP_AT=02:00
BACKUP_QUEUE_GB=${BACKUP_QUEUE_GB:-8}
C
    [ "${POOL:-on}" = off ] || echo POOL=on >>"$HERE/run/site-$s.conf"
    [ "${ALERTS:-off}" = off ] || cat >>"$HERE/run/site-$s.conf" <<C
ALERT_NAME="test database"
ALERT_SLACK=https://10.77.100.31/services/T000/B000/test
ALERT_EMAIL="oncall@example.com team@example.com"
ALERT_FROM=pgha@example.com
ALERT_SMTP=10.77.100.31:587
ALERT_SMTP_USER=alerts
ALERT_SMTP_PASSWORD=$APP_PASSWORD
ALERT_AFTER=${ALERT_AFTER:-60}
C
  done
}
# What the clients need: the cluster's CA certificate.
write_public() {
  mkdir -p "$HERE/run/public"
  docker run --rm --entrypoint pgha -v "$HERE/run/site-a.conf:/etc/pgha.conf:ro" pg-anywhere-pat/node ca >"$HERE/run/public/ca.crt"
}
up() {
  write_conf; dc build pg-a client-a >/dev/null 2>&1 || dc build pg-a client-a; write_public
  dc up -d >/dev/null 2>&1 || dc up -d; sleep 3
  for s in a b c d; do [ "$(docker inspect -f "{{.State.Running}}" "pg-anywhere-pat-pg-$s-1")" = true ] || { dc logs --tail 5 "pg-$s"; return 1; }; done
  wait_healthy 90 && echo "ready: leader at $(leader)"
}
case ${1:-help} in
  up) up ;;
  status) status_at a ;;
  reset) [ ! -f "$HERE/run/env" ] || dc down -v --remove-orphans -t 2 >/dev/null 2>&1; up ;;
  wipe) dc rm -sf pg-a pg-b pg-c >/dev/null 2>&1; docker volume rm pg-anywhere-pat_pg-a pg-anywhere-pat_pg-b pg-anywhere-pat_pg-c >/dev/null; up ;;
  down) docker rm -f pg-anywhere-pat-inbox >/dev/null 2>&1 || true; dc down -v --remove-orphans ;; # the first is from alerts.sh
  *) sed -n '2,/^set/{/^set/d;s/^# \{0,1\}//;p;}' "$0" ;;
esac
