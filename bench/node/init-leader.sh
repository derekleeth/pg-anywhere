#!/usr/bin/env bash
# Runs once, on the leader's first start: the replication account and the benchmark tables.
set -euo pipefail

psql -v ON_ERROR_STOP=1 -v pw="$REPLICATION_PASSWORD" -U postgres <<'SQL'
CREATE ROLE replicator WITH REPLICATION LOGIN PASSWORD :'pw';
CREATE TABLE accounts (id bigint PRIMARY KEY, balance bigint NOT NULL, note text NOT NULL);
INSERT INTO accounts SELECT i, 0, repeat('x', 80) FROM generate_series(1, 100000) i;
CREATE TABLE events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  account_id bigint NOT NULL,
  payload text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
VACUUM ANALYZE accounts;
SQL
echo "host replication replicator 10.77.100.0/24 scram-sha-256" >>"$PGDATA/pg_hba.conf"
