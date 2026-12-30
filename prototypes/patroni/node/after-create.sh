#!/bin/sh
# Test data only: the app role and the table that the writers fill. Patroni runs it once, with a connection string.
. /etc/pgha.conf
psql -X -q -v ON_ERROR_STOP=1 -v ap="$APP_PASSWORD" "$1" <<'S'
CREATE ROLE app LOGIN PASSWORD :'ap';
CREATE TABLE writes (id text PRIMARY KEY, driver text NOT NULL, created_at timestamptz NOT NULL DEFAULT now());
GRANT SELECT, INSERT ON writes TO app;
GRANT CONNECT ON DATABASE postgres TO app; -- by name, so that the connection pool serves it
S
