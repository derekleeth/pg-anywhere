#!/usr/bin/env bash
# The pgBattery prototype: three simulated sites on this machine (README.md).
#   proto.sh up       start it; the first leader is at site A
#   proto.sh status   `pgbattery status` at site A
#   proto.sh reset    start again with empty databases
#   proto.sh down     remove the containers and their data
set -euo pipefail
. "$(dirname "$0")/lib.sh"
write_conf() {
  local s n o
  mkdir -p "$HERE/run"
  [ -f "$HERE/run/env" ] || echo "TOKEN=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')" >"$HERE/run/env"
  . "$HERE/run/env"; export TOKEN
  for s in a b c; do
    n=$(num $s)
    {
      cat <<C
node_id = $n
listen_addr = "0.0.0.0:5432"
raft_addr = "0.0.0.0:5433"
metrics_addr = "0.0.0.0:9090"
mgmt_addr = "0.0.0.0:9091"
advertise_raft_addr = "10.77.100.1$n:5433"
advertise_mgmt_addr = "10.77.100.1$n:9091"
advertise_pg_addr = "10.77.100.1$n:5434"
pg_internal_port = 5434
pg_auth_mode = "trust"
pg_bin_dir = "/usr/lib/postgresql/18/bin"
pg_data_dir = "/var/lib/postgresql/state/data"
raft_data_dir = "/var/lib/postgresql/state/raft"
C
      for o in 1 2 3; do [ $o = $n ] || printf '\n[[peers]]\nid = %s\nraft_addr = "10.77.100.1%s:5433"\npg_addr = "10.77.100.1%s:5434"\n' $o $o $o; done
    } >"$HERE/run/site-$s.toml"
  done
}
up() {
  local i
  write_conf; dc up -d --build >/dev/null 2>&1 || dc up -d --build
  for ((i = 0; i < 60; i++)); do
    dc exec -T -u postgres pg-a psql -X -q -h 10.77.100.11 -U postgres -c "DO \$\$ BEGIN CREATE ROLE app LOGIN; EXCEPTION WHEN duplicate_object THEN END \$\$; CREATE TABLE IF NOT EXISTS writes (id text PRIMARY KEY, driver text NOT NULL, created_at timestamptz NOT NULL DEFAULT now()); GRANT SELECT, INSERT ON writes TO app" >/dev/null 2>&1 && break
    sleep 1
  done
  wait_healthy 90 && echo "ready: leader at $(leader)"
}
case ${1:-help} in
  up) up ;;
  status) status_at a ;;
  reset) [ ! -f "$HERE/run/env" ] || dc down -v -t 2 >/dev/null 2>&1; up ;;
  down) dc down -v --remove-orphans ;;
  *) sed -n '2,/^set/{/^set/d;s/^# \{0,1\}//;p;}' "$0" ;;
esac
