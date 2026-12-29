#!/usr/bin/env bash
# The troubleshooting check of docs/simplicity-test.md: causes one fault at a time at site C and records what
# `pgbattery status` and `pgbattery doctor` say at the two sites that still work.
#   faults.sh [number]...   all, or only these: 1 2 3 4
#   faults.sh 5             the full disk; first: SMALL_DISK=1 proto.sh reset, and keep SMALL_DISK=1 set
# There is no fault 6: pgBattery has no passwords, and the prototype uses no certificates.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
out="$HERE/results/faults"
mkdir -p "$out"
all=" ${*:-1 2 3 4} "
want() { [[ "$all" = *" $1 "* ]]; }
wait_healthy 60 || { echo "the cluster isn't whole"; exit 1; }
# Patterns for pkill -f start with [x], so that they don't match the shell that runs them.
inc() { dc exec -T pg-c timeout 45 sh -c "$1"; }
doctor_at() { dc exec -T "pg-$1" timeout 30 pgbattery doctor --discover localhost:9091 2>&1 | tr -d '\r'; }
report() { # <file name> <title>
  sleep "${WAIT:-25}"
  { echo "## $2"; for s in a b; do echo "status at $s:"; status_at $s; done; echo "doctor at a:"; doctor_at a; } | tee "$out/$1.txt"
}
mend() { local t=$SECONDS; if wait_healthy 90; then echo "whole again after $((SECONDS - t)) s"; else echo "NOT WHOLE AGAIN after: $1"; status_at a; fi; }
D=/var/lib/postgresql/state/data
stop_pg="gosu postgres /usr/lib/postgresql/18/bin/pg_ctl -D $D -m fast -w stop >/dev/null"

{ echo "## healthy"; status_at a; doctor_at a; } | tee "$out/0-healthy.txt"
if want 1; then
  { echo "## 1. Postgres stopped at C, nothing else wrong"; inc "$stop_pg"; mend 1; } | tee "$out/1-postgres-stopped.txt"
  # The Postgres program itself is moved away, because pgBattery repairs a missing data file by copying the database again.
  B=/usr/lib/postgresql/18/bin
  inc "mv $B/postgres $B/postgres.away; $stop_pg"
  report 1-postgres-cannot-start "1. Postgres stopped at C and can't start"
  inc "mv $B/postgres.away $B/postgres"; mend 1
fi
if want 2; then
  inc 'pkill -STOP -f "[p]gbattery --config"'; report 2-pgbattery-frozen "2. pgBattery frozen at C, Postgres running"
  inc 'pkill -CONT -f "[p]gbattery --config"'; mend 2
fi
if want 3; then
  cut_link a c; report 3-link-cut "3. Link between A and C cut"; heal_link a c; mend 3
fi
if want 4; then
  inc 'pkill -STOP -f "[w]alreceiver"'
  sql "$(leader)" "CREATE TABLE IF NOT EXISTS filler (i int, t text)" >/dev/null
  sql "$(leader)" "INSERT INTO filler SELECT i, repeat('x', 400) FROM generate_series(1, 200000) i" >/dev/null
  report 4-behind "4. C falls behind (its WAL receiver frozen)"
  inc 'pkill -CONT -f "[w]alreceiver"'; mend 4
fi
if want 5; then
  inc 'dd if=/dev/zero of=/var/lib/postgresql/fill bs=1M 2>/dev/null; df -h /var/lib/postgresql | tail -1'
  dc exec -T client-a python /app/writer.py 25 /logs/load.csv --drivers psycopg --workers 4 >/dev/null 2>&1 &
  report 5-disk "5. Disk full at C"
  wait; inc 'rm /var/lib/postgresql/fill'; mend 5
fi
