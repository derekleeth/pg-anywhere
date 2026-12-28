#!/usr/bin/env bash
# Starts a container as the leader, a standby or a client.
set -euo pipefail

# Durability settings are Postgres's defaults, written out because the results depend on them.
settings=(
  -c fsync=on -c full_page_writes=on -c synchronous_commit=on
  -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10 -c hot_standby=on
  -c shared_buffers=256MB -c max_connections=100 -c wal_receiver_status_interval=1s
)

case ${ROLE:?} in
  leader) exec docker-entrypoint.sh postgres "${settings[@]}" ;;
  standby)
    if [ ! -s "$PGDATA/PG_VERSION" ]; then
      until pg_isready -q -h "$LEADER_WAN" -U replicator; do sleep 1; done
      mkdir -p "$PGDATA"
      chown -R postgres:postgres "$PGDATA"
      chmod 700 "$PGDATA"
      # -R writes the connection to the leader; application_name is what synchronous_standby_names matches.
      PGPASSWORD=$REPLICATION_PASSWORD gosu postgres pg_basebackup -D "$PGDATA" -X stream -c fast -R -C -S "$SITE" \
        -d "host=$LEADER_WAN user=replicator application_name=$SITE"
    fi
    exec docker-entrypoint.sh postgres "${settings[@]}"
    ;;
  client) exec sleep infinity ;;
  *) echo "node: unknown ROLE $ROLE" >&2; exit 1 ;;
esac
