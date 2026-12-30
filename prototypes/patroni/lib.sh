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
STORES="garage-a garage-b garage-d https-a https-b https-d"
garage() { dc exec -T garage-a /garage "$@" 2>/dev/null | tr -d '\r'; }
