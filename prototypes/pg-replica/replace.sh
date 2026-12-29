#!/usr/bin/env bash
# Replaces a dead site: with apps writing at A and B, removes site C's server and its data, then starts an empty one
# under the same address. Shows whether the others kept accepting writes and how long C took to catch up.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
name="$(date -u +%H%M%S)-replace"
out="$HERE/results/$name"
mkdir -p "$out"
wait_healthy 60 || { echo "the cluster isn't whole"; statuses; exit 1; }
[ "$(leader)" != c ] || { echo "C is the leader; reset first"; exit 1; }
for x in a b; do dc exec -T client-$x python /app/writer.py ${WRITE:-50} "/logs/$name-$x.csv" & done
sleep 6
dc rm -sf pg-c >/dev/null 2>&1
docker volume rm pg-anywhere-pgr_pg-c >/dev/null || exit 1
sleep 8
t0=$SECONDS
dc up -d --no-deps pg-c >/dev/null 2>&1
whole=no; wait_healthy 60 && whole="$((SECONDS - t0)) s"
wait
{
  echo "leader after: $(leader); whole again after the empty server started: $whole"
  statuses | sed 's/ raft_port.*]//'
  dc exec -T client-a python /app/check.py "/logs/$name-a.csv" "/logs/$name-b.csv"
} | tr -d '\r' | tee "$out/result.txt"
