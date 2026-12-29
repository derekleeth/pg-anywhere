#!/usr/bin/env bash
# What does an app hear when it cancels a commit while no standby can confirm it? Postgres alone answers "INSERT 0 1"
# with a warning (docs/failure-modes.md). Freezes both standbys' WAL receivers for a few seconds.
. "$(dirname "$0")/lib.sh"
mkdir -p "$HERE/results/cancel"
wait_healthy 60 || exit 1
# statement_timeout does not interrupt this wait, so the app cancels, as a driver does when its own timeout ends.
l=$(leader)
for s in a b c; do [ $s = $l ] || dc exec -T pg-$s sh -c 'pkill -STOP -f "[w]alreceiver"'; done
dc exec -T client-a timeout -s INT -k 10 2 psql -X -h 10.77.100.11 -U app -d postgres \
  -c "INSERT INTO writes (id, driver) VALUES ('cancel-$RANDOM', 'cancel')" 2>&1 | tee "$HERE/results/cancel/result.txt"
for s in a b c; do [ $s = $l ] || dc exec -T pg-$s sh -c 'pkill -CONT -f "[w]alreceiver"'; done
wait_healthy 60 && echo "whole again"
