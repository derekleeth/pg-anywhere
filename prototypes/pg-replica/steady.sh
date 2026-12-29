#!/usr/bin/env bash
# Runs without any fault for <seconds> and counts elections, at the distances the cluster was started with:
#   AB=150 AC=150 BC=150 bash proto.sh reset && bash steady.sh 60
set -uo pipefail
. "$(dirname "$0")/lib.sh"
secs=${1:-60}
name="$(date -u +%H%M%S)-steady-${AB:-14}-${AC:-30.5}-${BC:-31.9}"
mkdir -p "$HERE/results/$name"
wait_healthy 60 || { echo "$name: the cluster isn't whole"; statuses; exit 1; }
terms() { for s in a b c; do dc exec -T "pg-$s" grep -acE "candidate|FENCE|DECISION" /var/lib/postgresql/18/docker.log | tr -d '\r'; done | xargs; }
before=$(terms)
for x in a b; do dc exec -T client-$x python /app/writer.py "$secs" "/logs/$name-$x.csv" & done
wait
{
  echo "leader $(leader); election, fence and decision lines per site before: $before, after: $(terms)"
  dc exec -T client-a python /app/check.py "/logs/$name-a.csv" "/logs/$name-b.csv"
} | tr -d '\r' | tee "$HERE/results/$name/result.txt"
