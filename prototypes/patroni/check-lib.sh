# Shared by backup.sh and storage.sh.
pgha() { local s=$1; shift; dc exec -T "pg-$s" timeout 300 pgha "$@" 2>&1 | tr -d '\r'; }
copy_sql() { dc exec -T -u postgres "pg-$1" psql -p 5433 -XAtc "$2" 2>&1 | tr -d '\r'; }
fingerprint="SELECT count(*) || ' rows, ' || md5(string_agg(id, ',' ORDER BY id)) FROM writes WHERE driver = 'backup-test'"
add() { sql "$(leader)" "INSERT INTO writes (id, driver) SELECT gen_random_uuid(), 'backup-test' FROM generate_series(1, $1)" >/dev/null; }
utcnow() { sleep 1; sql "$(leader)" "SELECT now() AT TIME ZONE 'UTC'"; sleep 1; } # a moment with nothing else around it
same() { [ "$2" = "$3" ] && echo "PASS: $1 ($3)" || { echo "FAIL: $1: expected $2, got $3"; }; }
backed_up() { # waits until the storage has everything up to now. Postgres pauses for a minute between its tries
  local l end=$((SECONDS + 240)) seg; l=$(leader)
  seg=$(sql "$l" "SELECT pg_walfile_name(pg_switch_wal())")
  while [ $SECONDS -lt $end ]; do
    [ "$(sql "$l" "SELECT last_archived_wal >= '$seg' FROM pg_stat_archiver")" = t ] && return; sleep 1
  done; echo "FAIL: not archived within 240 s"; return 1
}
first_backup() { local i; for i in $(seq 90); do status_at a | grep -q "last backup" && return; sleep 1; done; echo "FAIL: no first backup"; exit 1; }
clean_status() { local i; for i in $(seq "${1:-90}"); do status_at a | grep -q "all good" && { echo "status: all good after $i tries"; return; }; sleep 1; done; echo "FAIL: status"; status_at a; }
