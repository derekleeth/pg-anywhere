#!/usr/bin/env bash
# One site's server: does what the install steps and systemd would do, then keeps pgBattery running.
# It starts with --bootstrap once, at site A. An empty server later joins the cluster that exists.
set -uo pipefail
[ -z "${DELAYS:-}" ] || bash /net.sh sites $DELAYS || exit 1
S=/var/lib/postgresql/state
mkdir -p $S && chown -R postgres:postgres $S && chmod 700 $S
C="--config /etc/pgbattery.toml"
trap 'kill -TERM $p 2>/dev/null; wait $p; exit 0' TERM INT
while :; do
  if [ -e $S/joined ]; then a="run"
  elif [ "$NODE_ID" = 1 ] && [ ! -e /cluster/created ]; then a="run --bootstrap"
  else peer=1; [ "$NODE_ID" = 1 ] && peer=2; a="join --peer 10.77.100.1$peer:9091 --node-id $NODE_ID --voter"; fi
  [ "$a" = run ] || echo "node: first start: pgbattery $a"
  gosu postgres pgbattery $C $a & p=$!
  # The first start is over once this node knows the leader.
  while [ ! -e $S/joined ] && kill -0 $p 2>/dev/null; do
    sleep 1; curl -sf -m 2 localhost:9091/api/v1/cluster/leader >/dev/null && [ -e $S/data/PG_VERSION ] && touch $S/joined /cluster/created
  done
  wait $p; echo "node: pgbattery exited with $?; starting it again"
  sleep 1 & wait $!
done
