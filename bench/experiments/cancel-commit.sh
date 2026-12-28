# shellcheck shell=bash
# Run by `bench.sh cancel`. Shows that a commit canceled while waiting for a standby is NOT rolled back: it becomes
# visible on the leader though no other site has it. See docs/failure-modes.md, "Client disconnects during commit".

experiment_cleanup() { compose unpause pg-b pg-c >/dev/null 2>&1 || true; }
trap experiment_cleanup EXIT

in_node pg-a net.sh delay 0
set_mode quorum
settle
compose pause pg-b pg-c >/dev/null 2>&1
echo "== Both standbys are frozen. Insert a row and cancel it after 3 seconds:"
# psql turns the interrupt into a cancel request, as a driver does when its own timeout expires. (statement_timeout
# wouldn't do: Postgres stops that timer before it commits, so it never interrupts this wait.)
in_node pg-a timeout -s INT 3 psql -X -U postgres \
  -c "INSERT INTO events (account_id, payload) VALUES (1, 'canceled') RETURNING id" 2>&1 || true
echo "== The row, seen from another connection to the leader:"
in_node pg-a psql -X -U postgres -c "SELECT id, payload FROM events WHERE payload = 'canceled'"
echo "== WAL the standbys haven't confirmed (bytes):"
leader_sql "SELECT application_name || ': ' || pg_wal_lsn_diff(pg_current_wal_lsn(), flush_lsn) FROM pg_stat_replication ORDER BY 1"
