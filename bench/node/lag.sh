#!/usr/bin/env bash
# On the leader: samples each standby's lag twice a second for <seconds>, as CSV.
# bytes: WAL the leader has written that the standby hasn't replayed yet. ms: Postgres's own replay_lag.
set -euo pipefail

echo "epoch,standby,sync_state,replay_lag_bytes,replay_lag_ms"
end=$((SECONDS + ${1:?}))
while [ $SECONDS -lt $end ]; do
  echo "SELECT round(extract(epoch FROM clock_timestamp()), 3), application_name, sync_state,
          pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn),
          coalesce(round((extract(epoch FROM replay_lag) * 1000)::numeric, 1), 0)
        FROM pg_stat_replication ORDER BY application_name;"
  sleep 0.5
done | psql -X -q -At -F, -U postgres
