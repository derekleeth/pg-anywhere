#!/usr/bin/env bash
# The pg_replica prototype: three simulated sites on this machine (README.md).
#   proto.sh up       start it; the first leader is at site A (FIRST_LEADER=2 for B)
#   proto.sh status   what each site reports
#   proto.sh reset    start again with empty databases
#   proto.sh down     remove the containers and their data
set -euo pipefail
. "$(dirname "$0")/lib.sh"
if [ ! -f "$HERE/.env" ]; then
  for v in POSTGRES REPLICATION APP; do echo "${v}_PASSWORD=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"; done >"$HERE/.env"
fi
up() { dc up -d --build >/dev/null 2>&1 || dc up -d --build; wait_healthy 60 && echo "ready: leader at $(leader)"; }
case ${1:-help} in
  up) up ;;
  status) statuses ;;
  reset) dc down -v -t 2 >/dev/null 2>&1; up ;;
  down) dc down -v --remove-orphans ;;
  *) sed -n '2,/^set/{/^set/d;s/^# \{0,1\}//;p;}' "$0" ;;
esac
