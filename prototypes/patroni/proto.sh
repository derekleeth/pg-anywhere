#!/usr/bin/env bash
# The Patroni bundle prototype: three simulated sites on this machine (README.md).
#   proto.sh up       start it; the home site is A (HOME_SITE=b for B)
#   proto.sh status   `pgha status` at site A
#   proto.sh reset    start again with empty databases
#   proto.sh down     remove the containers and their data
# TTL (20) is the seconds until a silent leader is replaced.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
write_conf() {
  mkdir -p "$HERE/run"
  if [ ! -f "$HERE/run/env" ]; then
    for v in POSTGRES REPLICATION APP; do echo "${v}_PASSWORD=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"; done >"$HERE/run/env"
    . "$HERE/run/env"; export APP_PASSWORD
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
  done
}
up() { write_conf; dc up -d --build >/dev/null 2>&1 || dc up -d --build; wait_healthy 90 && echo "ready: leader at $(leader)"; }
case ${1:-help} in
  up) up ;;
  status) status_at a ;;
  reset) [ ! -f "$HERE/run/env" ] || dc down -v -t 2 >/dev/null 2>&1; up ;;
  down) dc down -v --remove-orphans ;;
  *) sed -n '2,/^set/{/^set/d;s/^# \{0,1\}//;p;}' "$0" ;;
esac
