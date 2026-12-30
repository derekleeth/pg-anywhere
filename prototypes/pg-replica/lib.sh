# Shared by proto.sh and the tests. Site letters a, b, c are nodes 1, 2, 3.
export MSYS_NO_PATHCONV=1
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && { pwd -W 2>/dev/null || pwd; })
# SMALL_DISK=1 gives site C a 1 GB disk (compose.small-disk.yml).
dc() { docker compose --project-directory "$HERE" -f "$HERE/compose.yml" ${SMALL_DISK:+-f "$HERE/compose.small-disk.yml"} "$@"; }
num() { case $1 in a) echo 1 ;; b) echo 2 ;; c) echo 3 ;; d) echo 4 ;; esac; }
sql() { dc exec -T -u postgres "pg-$1" psql -X -At -U postgres -c "$2" 2>&1 | tr -d '\r'; }
leader() { # prints the letter of the site that accepts writes
  local s
  for s in a b c; do
    [ "$(sql $s "SELECT NOT pg_is_in_recovery() AND current_setting('default_transaction_read_only') = 'off'")" = t ] && { echo $s; return; }
  done
  return 1
}
healthy() { # one writable leader, both standbys streaming, and a new row reaches both within 3 s
  local l s i id
  l=$(leader) && [ "$(sql "$l" "SELECT count(*) FROM pg_stat_replication WHERE state = 'streaming' AND sync_state = 'quorum'")" = 2 ] || return 1
  id=marker-$RANDOM$RANDOM
  sql "$l" "SET statement_timeout = '3s'; INSERT INTO writes (id, driver) VALUES ('$id', 'marker')" >/dev/null
  for s in a b c; do
    for ((i = 0; i < 6; i++)); do [ "$(sql $s "SELECT count(*) FROM writes WHERE id = '$id'")" = 1 ] && continue 2; sleep 0.5; done
    return 1
  done
}
wait_healthy() { local end=$((SECONDS + ${1:-60})); while [ $SECONDS -lt $end ]; do healthy && return; sleep 1; done; return 1; }
statuses() { # [site to ask] [site to leave out]: pg_replica's status covers one site only, so this asks each one
  local s; for s in a b c; do [ $s = "${2:-}" ] || echo "$s: $(sql $s 'SELECT replica.status()')"; done | sed 's/ raft_port.*]//'
}
site_log() { dc exec -T "pg-$1" sh -c "grep -a pg_replica /var/lib/postgresql/18/docker.log | tail -n 60"; }
elections() { dc exec -T "pg-$1" grep -acE "candidate|FENCE|DECISION" /var/lib/postgresql/18/docker.log | tr -d '\r'; }
VOLUMES=pg-anywhere-pgr
now() { dc exec -T client-a date +%s.%3N | tr -d '\r'; }
# Cuts or restores the link between two sites, on both ends and for their clients.
cut_link() { route_link add "$1" "$2"; }
# Cuts or restores both of a site's links in one step. Dropping what it sends is enough to stop both directions.
cut_site() { site_route add "$1"; }
heal_site() { site_route del "$1"; }
site_route() {
  local n cmd=
  for n in 1 2 3; do [ $n = "$(num "$2")" ] || cmd+="ip route $1 blackhole 10.77.100.1$n; ip route $1 blackhole 10.77.100.2$n; "; done
  dc exec -T "pg-$2" sh -c "$cmd" 2>/dev/null || true
}
heal_link() { route_link del "$1" "$2"; }
route_link() {
  local x y
  for x in "$2 $3" "$3 $2"; do
    set -- "$1" "$2" "$3" $x
    y=$(num "$5")
    dc exec -T "pg-$4" sh -c "ip route $1 blackhole 10.77.100.1$y; ip route $1 blackhole 10.77.100.2$y" 2>/dev/null || true
    [ "$4" = c ] || dc exec -T "client-$4" sh -c "ip route $1 blackhole 10.77.100.1$y" 2>/dev/null || true
  done
}
