#!/usr/bin/env bash
# Moves the leader to B and back to A while apps write, and looks for every acknowledged row. pgBattery has no command
# for this, only an HTTP request to the leader's management API.
#   switch.sh            the test
#   switch.sh <site>     only move the leader there
set -uo pipefail
. "$(dirname "$0")/lib.sh"
move() { local l; l=$(leader); dc exec -T pg-$l sh -c "curl -s -m 60 -X POST -H \"Authorization: Bearer \$PGBATTERY_MANAGEMENT_API_TOKEN\" localhost:9091/api/v1/cluster/transfer-leadership/$(num $1)"; echo; }
[ $# = 0 ] || { move $1; exit; }
name="$(date -u +%H%M%S)-switch"
mkdir -p "$HERE/results/$name"
wait_healthy 60 && [ "$(leader)" = a ] || { echo "needs a whole cluster with the leader at A"; exit 1; }
for x in a b; do dc exec -T client-$x python /app/writer.py 45 "/logs/$name-$x.csv" & done
sleep 6
for to in b a; do move $to; sleep 13; done | tee "$HERE/results/$name/result.txt"
wait; wait_healthy 30   # outside a pipe: a subshell can't wait for the writers, and the check must come after them
{ echo "leader at the end: $(leader)"
  dc exec -T client-a python /app/check.py "/logs/$name-a.csv" "/logs/$name-b.csv"; } | tr -d '\r' | tee -a "$HERE/results/$name/result.txt"
