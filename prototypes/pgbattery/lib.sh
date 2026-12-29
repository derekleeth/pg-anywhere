# The pg_replica prototype's helpers and tests, pointed at pgBattery.
. "$(dirname "${BASH_SOURCE[0]}")/../pg-replica/lib.sh"
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && { pwd -W 2>/dev/null || pwd; })
[ ! -f "$HERE/run/env" ] || { set -a; . "$HERE/run/env"; set +a; }
VOLUMES=pg-anywhere-pgb
HANG='[p]gbattery --config'
# Straight to the site's own Postgres, not through pgBattery's port 5432, which leads to the leader.
sql() { dc exec -T -u postgres "pg-$1" psql -X -At -h 127.0.0.1 -p 5434 -U postgres -c "$2" 2>&1 | tr -d '\r'; }
healthy() { # one leader, both standbys streaming, and a new row written at A reaches all sites within 3 s
  local l s i id
  l=$(leader) && [ "$(sql "$l" "SELECT count(*) FROM pg_stat_replication WHERE state = 'streaming'")" = 2 ] || return 1
  id=marker-$RANDOM$RANDOM
  dc exec -T -u postgres pg-a psql -X -At -h 10.77.100.11 -U postgres \
    -c "SET statement_timeout = '3s'; INSERT INTO writes (id, driver) VALUES ('$id', 'marker')" >/dev/null 2>&1
  for s in a b c; do
    for ((i = 0; i < 6; i++)); do [ "$(sql $s "SELECT count(*) FROM writes WHERE id = '$id'")" = 1 ] && continue 2; sleep 0.5; done
    return 1
  done
}
status_at() { dc exec -T "pg-$1" timeout 30 pgbattery status --discover localhost:9091 2>&1 | tr -d '\r'; }
statuses() { status_at "${1:-a}"; }
elections() { dc logs --no-log-prefix "pg-$1" 2>/dev/null | grep -ciE "became leader|leadership|election"; }
site_log() { dc logs --no-log-prefix --tail 1500 "pg-$1" 2>/dev/null | tail -n 200; }
