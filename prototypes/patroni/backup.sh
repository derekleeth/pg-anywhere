#!/usr/bin/env bash
# Tests the backups by restoring them and comparing every row.
#   backup.sh moment    restore a moment before a wrong DELETE, at site C, while the cluster runs
#   backup.sh gap       the storage is away, the leader dies with changes that it hasn't archived, a new leader takes over
#   backup.sh chain     the storage is away while the leader dies twice in a row; then a moment under each leader
#   backup.sh replace   replace the database at every site with a copy; then look at what was replaced
#   backup.sh lost      all three sites are lost; new empty ones get the database back
#   CONTROL=1 backup.sh gap   the same without pgha's catching up, to see that it is needed; reset afterwards
#   backup.sh load      a 1.5 GB database: what a backup costs the writers, and a leader that dies during one
#   backup.sh queue     the storage is away until WAL is dropped (BACKUP_QUEUE_GB=1 proto.sh reset first);
#                       with KEEP=1 the dropped files are still on the leader's disk when the storage returns
set -uo pipefail
. "$(dirname "$0")/lib.sh"
t=${1:?}; out="$HERE/results/backup"; mkdir -p "$out"
pgha() { local s=$1; shift; dc exec -T "pg-$s" timeout 300 pgha "$@" 2>&1 | tr -d '\r'; }
copy_sql() { dc exec -T -u postgres "pg-$1" psql -p 5433 -XAtc "$2" 2>&1 | tr -d '\r'; }
fingerprint="SELECT count(*) || ' rows, ' || md5(string_agg(id, ',' ORDER BY id)) FROM writes WHERE driver = 'backup-test'"
add() { sql "$(leader)" "INSERT INTO writes (id, driver) SELECT gen_random_uuid(), 'backup-test' FROM generate_series(1, $1)" >/dev/null; }
utcnow() { sleep 1; sql "$(leader)" "SELECT now() AT TIME ZONE 'UTC'"; sleep 1; } # a moment with nothing else around it
same() { [ "$2" = "$3" ] && echo "PASS: $1 ($3)" || { echo "FAIL: $1: expected $2, got $3"; }; }
backed_up() { # waits until the storage has everything up to now
  local l end=$((SECONDS + 120)) seg; l=$(leader)
  seg=$(sql "$l" "SELECT pg_walfile_name(pg_switch_wal())")
  while [ $SECONDS -lt $end ]; do
    [ "$(sql "$l" "SELECT last_archived_wal >= '$seg' FROM pg_stat_archiver")" = t ] && return; sleep 1
  done; echo "FAIL: not archived within 120 s"; return 1
}
first_backup() { local i; for i in $(seq 90); do status_at a | grep -q "last backup" && return; sleep 1; done; echo "FAIL: no first backup"; exit 1; }
clean_status() { local i; for i in $(seq "${1:-90}"); do status_at a | grep -q "all good" && { echo "status: all good after $i tries"; return; }; sleep 1; done; echo "FAIL: status"; status_at a; }
[ "$t" = lost ] || { wait_healthy 60 && first_backup || { echo "the cluster isn't whole"; exit 1; }; }
{
echo "== $t, leader $(leader)"
case $t in
  moment)
    add 1000; want=$(sql "$(leader)" "$fingerprint"); when=$(utcnow)
    sql "$(leader)" "DELETE FROM writes WHERE driver = 'backup-test'"; backed_up
    s=$SECONDS; pgha c copy "$when"; echo "took $((SECONDS - s)) s"
    same "the copy has the deleted rows" "$want" "$(copy_sql c "$fingerprint")"
    same "the live database is untouched" "" "$(sql "$(leader)" "$fingerprint")"
    copy_sql c "CREATE TABLE only_in_the_copy (i int)"
    pgha c status | grep -E "copy|good|PROBLEM"
    pgha c drop-copy; wait_healthy 10 && echo "cluster whole" ;;
  gap)
    if [ -n "${CONTROL:-}" ]; then
      for x in c b a; do dc exec -T pg-$x sed -i 's/^            lost = fill_wal(.*/            lost = []/' /usr/local/bin/pgha; dc restart pg-$x >/dev/null 2>&1; wait_healthy 90; done
      echo "CONTROL: catching up is turned off at $(for x in a b c; do dc exec -T pg-$x grep -c '^            lost = \[\]$' /usr/local/bin/pgha; done | xargs) places"
    fi
    dc stop -t 2 store >/dev/null 2>&1
    l=$(leader)
    for i in 1 2 3; do add 1000; sql "$l" "SELECT pg_switch_wal()" >/dev/null; done
    want=$(sql "$l" "$fingerprint"); when=$(utcnow); add 500; sql "$l" "SELECT pg_switch_wal()" >/dev/null
    sleep 5; echo "waiting in pg_wal at the leader: $(sql "$l" "SELECT count(*) FROM pg_ls_archive_statusdir() WHERE name LIKE '%.ready'") files"
    echo "status with the storage away:"; pgha b status | sed -n '/backups/p'
    dc kill "pg-$l" >/dev/null 2>&1
    for i in $(seq 60); do n=$(leader) && break; sleep 1; done; echo "killed leader: $l, new leader: $n"
    all=$(sql "$n" "$fingerprint")
    dc start store >/dev/null 2>&1; sleep 45; add 10; backed_up
    pgha c copy "$when"
    same "the copy has every row up to that moment" "$want" "$(copy_sql c "$fingerprint")"
    pgha c drop-copy
    dc start "pg-$l" >/dev/null 2>&1; wait_healthy 90 && echo "cluster whole"; clean_status ;;
  chain)
    dc pause store >/dev/null 2>&1
    wants=() whens=()
    for i in 1 2 3; do
      l=$(leader); add 1000; sql "$l" "SELECT pg_switch_wal()" >/dev/null; add 100
      wants+=("$(sql "$l" "$fingerprint")"); whens+=("$(utcnow)"); add 10
      echo "moment $i: under leader $l"; [ $i = 3 ] && break
      dc kill "pg-$l" >/dev/null 2>&1; for j in $(seq 60); do sleep 1; n=$(leader) && break; done
      dc start "pg-$l" >/dev/null 2>&1; wait_healthy 150 || echo "FAIL: not whole"
    done
    dc unpause store >/dev/null 2>&1; sleep 20; backed_up; clean_status 150
    for i in 0 1 2; do pgha c copy "${whens[$i]}" | grep -v "^copying\|^replaying"; same "moment $((i + 1))" "${wants[$i]}" "$(copy_sql c "$fingerprint")"; done
    pgha c drop-copy; for x in a b c; do dc logs --no-log-prefix "pg-$x" 2>&1 | grep "^pgha: sending" | sed "s/^/  $x: /"; done ;;
  replace)
    add 1000; want=$(sql "$(leader)" "$fingerprint"); when=$(utcnow)
    add 5; middle=$(sql "$(leader)" "$fingerprint"); then=$(utcnow); add 2; wrong=$(sql "$(leader)" "$fingerprint"); backed_up
    tli=$(sql "$(leader)" "SELECT timeline_id FROM pg_control_checkpoint()")
    pgha b copy "$when"; s=$SECONDS; pgha b use-copy --yes
    wait_healthy 120 && echo "whole after $((SECONDS - s)) s, leader $(leader)" || { echo "FAIL: not whole"; status_at a; }
    for x in a b c; do same "site $x has the restored rows" "$want" "$(sql $x "$fingerprint")"; done
    clean_status
    for i in $(seq 60); do pgha a backups | tail -n 2 | grep -q full && [ "$(pgha a backups | grep -c full)" -ge 2 ] && break; sleep 2; done
    pgha a backups
    pgha c copy latest "$tli" | tail -n 1
    same "what was replaced can still be copied" "$wrong" "$(copy_sql c "$fingerprint")"
    pgha c copy "$then" | tail -n 1
    same "so can a moment in between" "$middle" "$(copy_sql c "$fingerprint")"
    pgha c drop-copy ;;
  lost)
    wait_healthy 60 && first_backup; add 1000; backed_up; want=$(sql "$(leader)" "$fingerprint")
    s=$SECONDS; bash "$HERE/proto.sh" wipe
    echo "status of the new empty cluster:"; sleep 12; status_at a | grep backups
    pgha a copy latest; pgha a use-copy --yes
    wait_healthy 120 && echo "whole after $((SECONDS - s)) s" || { echo "FAIL: not whole"; status_at a; }
    for x in a b c; do same "site $x has the rows" "$want" "$(sql $x "$fingerprint")"; done
    clean_status; pgha a backups ;;
  load)
    l=$(leader)
    sql "$l" "CREATE TABLE big AS SELECT i, encode(sha512(i::text::bytea), 'hex') || encode(sha512((-i)::text::bytea), 'hex') AS t FROM generate_series(1, 5000000) i" >/dev/null
    echo "database: $(sql "$l" "SELECT pg_size_pretty(pg_database_size('postgres'))")"; backed_up
    writers() { for x in a b; do dc exec -T client-$x python /app/writer.py 40 "/logs/$1-$x.csv" --drivers psycopg,asyncpg & done; }
    writers without; wait
    writers with; sleep 3; s=$(date +%s%N)
    # A full backup, not the incremental one that `pgha backup` takes when there already is a full one.
    dc exec -T -u postgres "pg-$l" pgbackrest --config=/var/lib/postgresql/pgbackrest.conf --stanza=main --type=full backup 2>&1 | grep -i error
    echo "full backup took $((($(date +%s%N) - s) / 1000000)) ms"; wait
    dc exec -T client-a python /app/check.py /logs/without-a.csv /logs/without-b.csv /logs/with-a.csv /logs/with-b.csv
    s=$(date +%s%N); pgha c copy latest | tail -n 1; echo "copy took $((($(date +%s%N) - s) / 1000000)) ms"
    same "rows in the copy" 5000000 "$(copy_sql c "SELECT count(*) FROM big")"; pgha c drop-copy
    echo "the leader dies during a full backup:"
    writers dies; sleep 3
    dc exec -T -u postgres "pg-$l" pgbackrest --config=/var/lib/postgresql/pgbackrest.conf --stanza=main --type=full backup >/dev/null 2>&1 &
    sleep 3; echo "running at the kill: $(dc exec -T "pg-$l" pgrep -fc 'type=full')"; dc kill "pg-$l" >/dev/null 2>&1; sleep 25; dc start "pg-$l" >/dev/null 2>&1; wait
    wait_healthy 90 && echo "cluster whole, leader $(leader)"
    dc exec -T client-a python /app/check.py /logs/dies-a.csv /logs/dies-b.csv
    pgha a backup; clean_status; pgha a backups ;;
  queue)
    dc stop -t 2 store >/dev/null 2>&1; l=$(leader)
    sql "$l" "CREATE TABLE IF NOT EXISTS filler (i int, t text)" >/dev/null
    for i in 1 2 3 4; do sql "$l" "INSERT INTO filler SELECT i, repeat('x', 400) FROM generate_series(1, 1000000) i; TRUNCATE filler" >/dev/null; done
    for i in $(seq 40); do dc logs --no-log-prefix "pg-$l" 2>&1 | grep -q "dropped WAL file" && break; sleep 2; done
    echo "WAL files dropped: $(dc logs --no-log-prefix "pg-$l" 2>&1 | grep -c 'dropped WAL file')"; sql "$l" "SELECT pg_size_pretty(sum(size)) || ' in pg_wal' FROM pg_ls_waldir()"
    [ -n "${KEEP:-}" ] || { sql "$l" CHECKPOINT; sql "$l" CHECKPOINT; sql "$l" "SELECT pg_size_pretty(sum(size)) || ' in pg_wal after Postgres has removed old files' FROM pg_ls_waldir()"; }
    n=$(date -u '+%Y-%m-%d %H:%M:%S'); dc start store >/dev/null 2>&1
    sleep 40; backed_up; clean_status; echo "storage back at $n"; pgha a backups
    echo "files sent again from the leader's disk: $(dc logs --no-log-prefix "pg-$l" 2>&1 | grep -c '^pgha: sending'); $(dc logs --no-log-prefix "pg-$l" 2>&1 | grep '^pgha: .*missing')"
    pgha b backups | tail -n 1 | grep -q "except some moments" && named=yes || named=no
    same "status names a missing stretch" "$([ -n "${KEEP:-}" ] && echo no || echo yes)" "$named"
    add 100; want=$(sql "$l" "$fingerprint"); backed_up; pgha c copy latest | tail -n 1
    same "the latest moment can be restored" "$want" "$(copy_sql c "$fingerprint")"; pgha c drop-copy ;;
esac
} | tee "$out/$t${CONTROL:+-control}${KEEP:+-keep}.txt"
! grep -q FAIL "$out/$t${CONTROL:+-control}${KEEP:+-keep}.txt"
