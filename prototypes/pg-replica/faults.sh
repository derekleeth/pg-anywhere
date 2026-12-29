#!/usr/bin/env bash
# The troubleshooting check of docs/simplicity-test.md: causes one fault at a time at site C and records what
# replica.status(), pg_replica's one status command, says at the two sites that still work.
#   faults.sh                 every fault but the full disk (about 2 minutes)
#   faults.sh <number>...     only these: 1 2a 2b 3 4 6
#   faults.sh disk            the full disk; first: SMALL_DISK=1 proto.sh reset, and keep SMALL_DISK=1 set
set -uo pipefail
. "$(dirname "$0")/lib.sh"
out="$HERE/results/faults"
mkdir -p "$out"
wait_healthy 60 || { echo "the cluster isn't whole"; exit 1; }
# Patterns for pkill -f start with [x], so that they don't match the shell that runs them.
inc() { dc exec -T pg-c timeout 45 sh -c "$1"; }
short() { sed 's/ raft_port.*]//'; }
report() { # <file name> <title>: status now against the healthy status
  local s
  sleep "${WAIT:-12}"
  {
    echo "## $2"
    for s in a b; do
      echo "$s: $(sql $s 'SELECT replica.status()' | short)"
      [ "$(sql $s 'SELECT replica.status()' | short)" = "${base[$s]}" ] && echo "   (word for word the same as when healthy)"
    done
    echo "for comparison, pg_stat_replication at the leader: $(sql "$(leader)" "SELECT string_agg(application_name || ' ' || state || ' ' || pg_wal_lsn_diff(pg_current_wal_lsn(), flush_lsn) || ' bytes behind', '; ') FROM pg_stat_replication")"
  } | tee "$out/$1.txt"
}
declare -A base
for s in a b; do base[$s]=$(sql $s 'SELECT replica.status()' | short); done
mend() { wait_healthy 60 || echo "NOT WHOLE AGAIN after: $1"; for s in a b; do base[$s]=$(sql $s 'SELECT replica.status()' | short); done; }
load() { dc exec -T client-a python /app/writer.py "$1" /logs/load.csv --drivers psycopg --workers 4 >/dev/null 2>&1 & }
PGCTL='gosu postgres pg_ctl -D "$PGDATA" -m fast -w'

if [ "${1:-}" = disk ]; then
  inc 'dd if=/dev/zero of=/var/lib/postgresql/fill bs=1M 2>/dev/null; df -h /var/lib/postgresql | tail -1'
  load 25
  report 5-disk "5. Disk full at C"
  inc 'tail -n 5 /var/lib/postgresql/18/docker.log; rm /var/lib/postgresql/fill'
  wait; mend disk
  exit
fi
want() { [ $# = 1 ] || [[ " ${*:2} " = *" $1 "* ]]; }
{ echo "## healthy"; for s in a b; do echo "$s: ${base[$s]}"; done; } | tee "$out/0-healthy.txt"

if want 1 "$@"; then
  inc "touch /run/postgres-stopped; $PGCTL stop >/dev/null"
  report 1-postgres-stopped "1. Postgres stopped at C"
  inc "rm /run/postgres-stopped"; mend 1
fi

if want 2a "$@"; then
  inc 'pkill -STOP -f "[p]g_replica supervisor"'
  report 2a-worker-frozen "2. pg_replica's worker frozen at C"
  inc 'pkill -CONT -f "[p]g_replica supervisor"'; mend 2a
fi

if want 2b "$@"; then
  inc 'pkill -STOP -f "[w]atchdog.sh"'
  report 2b-watchdog-frozen "2. Watchdog frozen at C"
  inc 'pkill -CONT -f "[w]atchdog.sh"'; mend 2b
fi

if want 3 "$@"; then
  cut_link a c
  report 3-link-cut "3. Link between A and C cut"
  heal_link a c; mend 3
fi

if want 4 "$@"; then
  load 14
  inc 'pkill -STOP -f "[w]alreceiver"'
  report 4-behind "4. C falls behind (its WAL receiver frozen)"
  inc 'pkill -CONT -f "[w]alreceiver"'; wait; mend 4
fi

if want 6 "$@"; then
  inc "cp /var/lib/postgresql/.pgpass /root/pw; sed -i 's/replicator:.*/replicator:wrong/' /var/lib/postgresql/.pgpass; $PGCTL stop >/dev/null"
  report 6-wrong-password "6. Wrong replication password at C"
  inc "cat /root/pw >/var/lib/postgresql/.pgpass; $PGCTL stop >/dev/null"; mend 6
fi
