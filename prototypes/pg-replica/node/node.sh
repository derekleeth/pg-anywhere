#!/usr/bin/env bash
# One site's server. Sets the site up on its first start, then does what systemd would do: keeps Postgres running.
# Everything here is glue that pg_replica doesn't ship. The manual equivalent is counted in docs/pg-replica-results.md.
set -uo pipefail

export PGPASSFILE=/var/lib/postgresql/.pgpass
LOG=/var/lib/postgresql/18/docker.log # rejoin.sh logs to this path too
REJOINING=/tmp/pg_replica_rejoin_active # made by rejoin.sh while it works
STOPPED=/run/postgres-stopped           # made by the tests, like `systemctl stop`
as_pg() { gosu postgres "$@"; }

# shellcheck disable=SC2086
[ -z "${DELAYS:-}" ] || bash /net.sh sites $DELAYS || exit 1
rm -f "$REJOINING"

if [ ! -s "$PGDATA/PG_VERSION" ]; then
  mkdir -p /var/lib/postgresql/raft "$PGDATA"
  printf '*:*:*:replicator:%s\n*:*:*:postgres:%s\n' "$REPLICATION_PASSWORD" "$POSTGRES_PASSWORD" >"$PGPASSFILE"
  chown -R postgres:postgres /var/lib/postgresql
  chmod 600 "$PGPASSFILE" && chmod 700 "$PGDATA"
  if [ "$FIRST_LEADER" = "$NODE_ID" ] && [ ! -e /cluster/created ]; then
    pw=/var/lib/postgresql/.pw && printf "%s" "$POSTGRES_PASSWORD" >"$pw" && chown postgres "$pw" && chmod 600 "$pw"
    as_pg initdb -D "$PGDATA" -U postgres --auth-local=trust --auth-host=scram-sha-256 --pwfile="$pw" >/dev/null || exit 1
    rm "$pw"
    echo "host all all 10.77.100.0/24 scram-sha-256" >>"$PGDATA/pg_hba.conf"
    echo "host replication replicator 10.77.100.0/24 scram-sha-256" >>"$PGDATA/pg_hba.conf"
    # First without pg_replica: it fences the node while it has no majority.
    as_pg pg_ctl -D "$PGDATA" -l "$LOG" -w start -o "-c listen_addresses=" >/dev/null || exit 1
    as_pg psql -X -q -v ON_ERROR_STOP=1 -v rp="$REPLICATION_PASSWORD" -v ap="$APP_PASSWORD" -f /setup.sql || exit 1
    as_pg pg_ctl -D "$PGDATA" -w stop >/dev/null
    echo "include '/etc/pg-replica.conf'" >>"$PGDATA/postgresql.conf"
    touch /cluster/created
  else
    # From whichever site leads now. The leader's own postgresql.conf comes along and includes this site's settings.
    # While the cluster forms, the first leader is still read-only, so then any node that isn't a standby will do.
    clone() {
      as_pg pg_basebackup -D "$PGDATA" -X stream -c fast -R \
        -d "host=10.77.100.11,10.77.100.12,10.77.100.13 user=replicator target_session_attrs=$1 connect_timeout=3 application_name=node$NODE_ID"
    }
    until clone read-write 2>/dev/null || clone primary; do
      as_pg find "$PGDATA" -mindepth 1 -delete
      sleep 2
    done
  fi
fi

trap 'as_pg pg_ctl -D "$PGDATA" -m fast -w stop; exit 0' TERM INT
while :; do
  if [ ! -e "$STOPPED" ] && [ ! -e "$REJOINING" ] && ! as_pg pg_ctl -D "$PGDATA" status >/dev/null 2>&1; then
    as_pg pg_ctl -D "$PGDATA" -l "$LOG" -w start >/dev/null 2>&1 || echo "node: Postgres didn't start; see $LOG"
  fi
  sleep 1 &
  wait $!
done
