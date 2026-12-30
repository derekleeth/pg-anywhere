#!/usr/bin/env bash
# The troubleshooting check of docs/simplicity-test.md: causes one fault at a time at site C and records what
# `pgha status` says at the two sites that still work.
#   faults.sh [number]...   all, or only these: 1 2a 2b 2c 3 4 6, and with backups on 7 8 9 10 11;
#                           12 with the connection pool on
#   faults.sh 5             the full disk; first: SMALL_DISK=1 proto.sh reset, and keep SMALL_DISK=1 set
set -uo pipefail
. "$(dirname "$0")/lib.sh"
out="$HERE/results/faults"
mkdir -p "$out"
all=" ${*:-1 2a 2b 2c 3 4 6 7 8 9 10 11 12} "
want() { [[ "$all" = *" $1 "* ]]; }
wait_healthy 60 || { echo "the cluster isn't whole"; exit 1; }
# Patterns for pkill -f start with [x], so that they don't match the shell that runs them.
inc() { dc exec -T pg-c timeout 45 sh -c "$1"; }
report() { # <file name> <title>
  sleep "${WAIT:-25}"
  { echo "## $2"; for s in a b; do echo "at $s:"; status_at $s | sed 's/^/  /'; done; } | tee "$out/$1.txt"
}
mend() { local t=$SECONDS; if wait_healthy 90; then echo "whole again after $((SECONDS - t)) s"; else echo "NOT WHOLE AGAIN after: $1"; status_at a; fi; }
D=/var/lib/postgresql/18/docker
stop_pg="gosu postgres /usr/lib/postgresql/18/bin/pg_ctl -D $D -m fast -w stop >/dev/null"

{ echo "## healthy"; status_at a; } | tee "$out/0-healthy.txt"
if want 1; then
  { echo "## 1. Postgres stopped at C, nothing else wrong"; inc "$stop_pg"; mend 1; } | tee "$out/1-postgres-stopped.txt"
  inc "mv $D/global/pg_control $D/global/pg_control.away; $stop_pg"
  report 1-postgres-cannot-start "1. Postgres stopped at C and can't start"
  inc "mv $D/global/pg_control.away $D/global/pg_control"; mend 1
fi
if want 2a; then
  inc 'pkill -STOP -x etcd'; report 2a-etcd-frozen "2. etcd frozen at C"; inc 'pkill -CONT -x etcd'; mend 2a
fi
if want 2b; then
  inc 'pkill -STOP -f "[p]atroni.yml"'; report 2b-patroni-frozen "2. Patroni frozen at C"
  inc 'pkill -CONT -f "[p]atroni.yml"'; mend 2b
fi
if want 2c; then
  inc 'pkill -STOP -f "[p]gha run"'; report 2c-pgha-frozen "2. pgha frozen at C"; inc 'pkill -CONT -f "[p]gha run"'; mend 2c
fi
if want 3; then
  cut_link a c; report 3-link-cut "3. Link between A and C cut"; heal_link a c; mend 3
fi
if want 4; then
  inc 'pkill -STOP -f "[w]alreceiver"'
  sql "$(leader)" "CREATE TABLE IF NOT EXISTS filler (i int, t text); INSERT INTO filler SELECT i, repeat('x', 400) FROM generate_series(1, 200000) i; TRUNCATE filler" >/dev/null
  report 4-behind "4. C falls behind (its WAL receiver frozen)"
  inc 'pkill -CONT -f "[w]alreceiver"'; mend 4
fi
if want 5; then
  inc 'dd if=/dev/zero of=/var/lib/postgresql/fill bs=1M 2>/dev/null; df -h /var/lib/postgresql | tail -1'
  dc exec -T client-a python /app/writer.py 25 /logs/load.csv --drivers psycopg --workers 4 >/dev/null 2>&1 &
  report 5-disk "5. Disk full at C"
  wait; inc 'rm /var/lib/postgresql/fill'; mend 5
fi
if want 6; then
  cp "$HERE/run/site-c.conf" "$HERE/run/site-c.good"
  sed "s/^CLUSTER_KEY=.*/CLUSTER_KEY=$(printf 'f%.0s' {1..64})/" "$HERE/run/site-c.good" >"$HERE/run/site-c.conf"
  dc restart pg-c >/dev/null 2>&1
  report 6-wrong-key "6. Wrong key in C's config file"
  echo "at c:"; status_at c | sed 's/^/  /' | tee -a "$out/6-wrong-key.txt"
  cat "$HERE/run/site-c.good" >"$HERE/run/site-c.conf"; rm "$HERE/run/site-c.good"
  dc restart pg-c >/dev/null 2>&1; mend 6
fi
if want 12 && grep -q ^POOL=on "$HERE/run/site-c.conf"; then
  inc 'until pgrep -x pgdog >/dev/null; do sleep 1; done; pkill -STOP -x pgdog'; report 12-pgdog-frozen "12. PgDog frozen at C"; inc 'pkill -CONT -x pgdog'; mend 12
fi
grep -q ^STORAGE= "$HERE/run/site-c.conf" || exit 0
clean() { local i; for i in $(seq 120); do status_at a | grep -q "all good" && { echo "status is clean again after $i tries"; return; }; sleep 1; done; echo "NOT CLEAN AGAIN after: $1"; status_at a; }
if want 7; then
  freeze_store a b d; sql "$(leader)" "SELECT pg_switch_wal()" >/dev/null
  WAIT=60 report 7-storage-down "7. Backup storage frozen at all three sites"; thaw_store a b d; mend 7; clean 7
fi
if want 8; then
  l=$(leader); cp "$HERE/run/site-$l.conf" "$HERE/run/good"
  sed "s/^BACKUP_KEY=.*/BACKUP_KEY=$(printf 'f%.0s' {1..64})/" "$HERE/run/good" >"$HERE/run/site-$l.conf"
  dc restart "pg-$l" >/dev/null 2>&1; wait_healthy 90; [ "$(leader)" = "$l" ] || dc exec -T "pg-$l" pgha switch "$l" >/dev/null 2>&1
  sleep 5; sql "$(leader)" "SELECT pg_switch_wal()" >/dev/null
  WAIT=45 report 8-wrong-backup-key "8. Wrong BACKUP_KEY at the leader, site $l"
  cat "$HERE/run/good" >"$HERE/run/site-$l.conf"; rm "$HERE/run/good"; dc restart "pg-$l" >/dev/null 2>&1; mend 8; clean 8
fi
if want 9; then
  dc stop -t 2 pg-d >/dev/null 2>&1
  report 9-storage-site-down "9. Storage site D down"; dc start pg-d >/dev/null 2>&1; mend 9; clean 9
fi
if want 10; then
  dc exec -T pg-b pkill -STOP -x garage
  report 10-garage-frozen "10. Only Garage frozen at B, its HTTPS still answers"; dc exec -T pg-b pkill -CONT -x garage; mend 10; clean 10
fi
if want 11; then
  cp "$HERE/run/site-d.conf" "$HERE/run/good"
  sed "s/^CLUSTER_KEY=.*/CLUSTER_KEY=$(printf 'f%.0s' {1..64})/" "$HERE/run/good" >"$HERE/run/site-d.conf"; dc restart pg-d >/dev/null 2>&1
  report 11-wrong-key-storage "11. Wrong CLUSTER_KEY at storage site D"
  cat "$HERE/run/good" >"$HERE/run/site-d.conf"; rm "$HERE/run/good"; dc restart pg-d >/dev/null 2>&1; mend 11; clean 11
fi
