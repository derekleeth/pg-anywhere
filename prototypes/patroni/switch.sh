#!/usr/bin/env bash
# Moves the leader to B and back to A with `pgha switch` while apps write, and looks for every acknowledged row.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
name="$(date -u +%H%M%S)-switch"
mkdir -p "$HERE/results/$name"
wait_healthy 60 && [ "$(leader)" = a ] || { echo "needs a whole cluster with the leader at A"; exit 1; }
for x in a b; do dc exec -T client-$x python /app/writer.py 45 "/logs/$name-$x.csv" ${WRITER_ARGS:-} & done
sleep 6
for to in b a; do dc exec -T pg-c pgha switch $to 2>&1 | grep -i switched; sleep 13; done
wait; wait_healthy 30
{ echo "leader at the end: $(leader)"
  dc exec -T client-a python /app/check.py "/logs/$name-a.csv" "/logs/$name-b.csv"; } | tr -d '\r' | tee "$HERE/results/$name/result.txt"
