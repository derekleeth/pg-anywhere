-- Once, at the first leader. The grants let pg_rewind work without a superuser.
CREATE ROLE replicator WITH REPLICATION LOGIN PASSWORD :'rp';
GRANT pg_monitor TO replicator;
GRANT EXECUTE ON FUNCTION pg_catalog.pg_ls_dir(text, boolean, boolean) TO replicator;
GRANT EXECUTE ON FUNCTION pg_catalog.pg_stat_file(text, boolean) TO replicator;
GRANT EXECUTE ON FUNCTION pg_catalog.pg_read_binary_file(text) TO replicator;
GRANT EXECUTE ON FUNCTION pg_catalog.pg_read_binary_file(text, bigint, bigint, boolean) TO replicator;
CREATE EXTENSION pg_replica;
CREATE ROLE app LOGIN PASSWORD :'ap';
CREATE TABLE writes (id text PRIMARY KEY, driver text NOT NULL, created_at timestamptz NOT NULL DEFAULT now());
GRANT SELECT, INSERT ON writes TO app;
