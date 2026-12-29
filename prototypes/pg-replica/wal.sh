#!/usr/bin/env bash
# Writes about 1.5 GB of WAL and shows how much of it the leader keeps although both standbys have it.
. "${LIB:-$(dirname "$0")/lib.sh}"
mkdir -p "$HERE/results/wal"
wait_healthy 60 || exit 1
l=$(leader)
show() { sql "$l" "SELECT pg_size_pretty(sum(size)) || ' in pg_wal; wal_keep_size ' || current_setting('wal_keep_size') || ', max_wal_size ' || current_setting('max_wal_size') FROM pg_ls_waldir()"
  sql "$l" "SELECT 'slot ' || slot_name || ': active ' || active || ', holds back ' || pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) FROM pg_replication_slots ORDER BY 1"
  sql "$l" "SELECT application_name || ': ' || pg_wal_lsn_diff(pg_current_wal_lsn(), flush_lsn) || ' bytes behind' FROM pg_stat_replication ORDER BY 1"; }
{
  echo "before:"; show
  sql "$l" "CREATE TABLE filler (i int, t text)"
  for i in 1 2 3; do sql "$l" "INSERT INTO filler SELECT i, repeat('x', 400) FROM generate_series(1, 1100000) i; TRUNCATE filler"; done
  sleep 5; sql "$l" "CHECKPOINT"; sql "$l" "CHECKPOINT"
  echo "after:"; show
} | tee "$HERE/results/wal/result.txt"
