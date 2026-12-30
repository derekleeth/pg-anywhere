# The pg_replica prototype's helpers and tests, pointed at the Patroni bundle.
. "$(dirname "${BASH_SOURCE[0]}")/../pg-replica/lib.sh"
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && { pwd -W 2>/dev/null || pwd; })
[ ! -f "$HERE/run/env" ] || { set -a; . "$HERE/run/env"; set +a; }
VOLUMES=pg-anywhere-pat
HANG='[p]atroni.yml'
status_at() { dc exec -T "pg-$1" timeout 30 pgha status 2>&1 | tr -d '\r'; }
statuses() { status_at "${1:-a}"; }
elections() { dc logs --no-log-prefix "pg-$1" 2>/dev/null | grep -cE "promoted self|demoted self|elected leader|became candidate|lost leader"; }
site_log() { dc logs --no-log-prefix --tail 1500 "pg-$1" 2>/dev/null | grep -vE "checkpoint (starting|complete)|the leader with the lock|a secondary, and following" | tail -n 150; }
# Garage and Caddy at a storage site (a, b or d). pgha starts them again when they stop, so the tests freeze them.
freeze_store() { local s; for s in "$@"; do dc exec -T "pg-$s" sh -c 'pkill -STOP -x garage; pkill -STOP -x caddy'; done; }
thaw_store() { local s; for s in "$@"; do dc exec -T "pg-$s" sh -c 'pkill -CONT -x garage; pkill -CONT -x caddy'; done; }
garage() { local s=$1; shift; dc exec -T "pg-$s" garage -c /run/pgha-storage/garage.toml "$@" 2>/dev/null | tr -d '\r'; }
# As in the other prototype, but D counts too.
site_route() {
  local n cmd=
  for n in 1 2 3 4; do [ $n = "$(num "$2")" ] || cmd+="ip route $1 blackhole 10.77.100.1$n; ip route $1 blackhole 10.77.100.2$n; "; done
  dc exec -T "pg-$2" sh -c "$cmd" 2>/dev/null || true
}
