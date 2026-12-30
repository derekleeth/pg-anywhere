#!/usr/bin/env bash
# Tests the connection pool (PgDog, port 6432). For failovers through it: WRITER_ARGS="--port 6432" test.sh failover <fault>
#   pool.sh many     500 app connections at once, directly and through the pool
#   pool.sh apps     SQLAlchemy with three drivers, Alembic, and whether apps can disturb each other. Needs `app.sh up` first
#   pool.sh login    new apps, changed and expired passwords, and who can't get in
#   pool.sh cancel   apps that cancel all the time while no commit can be confirmed by a standby
#   pool.sh limit    what `pgha status` says when apps wait for connections, and when PgDog is frozen
set -uo pipefail
. "$(dirname "$0")/lib.sh"
. "$HERE/check-lib.sh"
t=${1:?}; out="$HERE/results/pool"; mkdir -p "$out"
app() { dc exec -T client-a python - "$@" <"$HERE/pool_client.py" 2>&1 | tr -d '\r'; }
su() { dc exec -T -u postgres "pg-$(leader)" psql -XAtq ${DB:+-d $DB} -c "$1" 2>&1 | tr -d '\r'; }
wait_healthy 60 || { echo "the cluster isn't whole"; exit 1; }
{
echo "== $t, leader $(leader)"
case $t in
  many)
    peak() { for i in $(seq 10); do sql "$(leader)" "SELECT count(*) FROM pg_stat_activity WHERE usename = 'app'"; sleep 2; done | sort -n | tail -n 1; }
    echo "max_connections: $(sql "$(leader)" "SHOW max_connections")"
    for port in 5432 6432; do
      peak >"$out/peak" & app many $port 500; wait; echo "  the most database connections by apps at the leader: $(cat "$out/peak")"; sleep 3
    done; rm "$out/peak" ;;
  apps)
    su "DROP DATABASE IF EXISTS shop WITH (FORCE)" >/dev/null; su "DROP ROLE IF EXISTS owner1" >/dev/null; su "CREATE ROLE owner1 LOGIN PASSWORD '$APP_PASSWORD'" ; su "CREATE DATABASE shop OWNER owner1"
    sleep 12; app compat; app alembic; su "DROP DATABASE shop WITH (FORCE)"; su "DROP ROLE owner1" ;;
  login)
    su "DROP DATABASE IF EXISTS shop2 WITH (FORCE)" >/dev/null; su "DROP ROLE IF EXISTS new1" >/dev/null
    su "CREATE ROLE new1 LOGIN PASSWORD 'first'"; su "CREATE DATABASE shop2 OWNER new1"
    s=$SECONDS; until [ "$(app login new1 first shop2)" = ok ] || [ $((SECONDS - s)) -gt 60 ]; do sleep 1; done; echo "a new app could log in after $((SECONDS - s)) s"
    same "its password is checked" yes "$(app login new1 wrong shop2 | grep -q refused && echo yes)"
    same "another app's database is refused" yes "$(app login new1 first postgres | grep -q refused && echo yes)"
    same "the superuser is refused" yes "$(app login postgres x postgres | grep -q refused && echo yes)"
    su "ALTER ROLE new1 PASSWORD 'second'"; sleep 8
    same "after a change, the old password is refused" yes "$(app login new1 first shop2 | grep -q refused && echo yes)"
    same "and the new one works" ok "$(app login new1 second shop2)"
    su "ALTER ROLE new1 VALID UNTIL '2020-01-01'"; sleep 8
    same "an expired password is refused" yes "$(app login new1 second shop2 | grep -q refused && echo yes)"
    su "DROP DATABASE shop2 WITH (FORCE)"; su "DROP ROLE new1"; sleep 8
    same "a removed app is refused" yes "$(app login new1 second shop2 | grep -q refused && echo yes)" ;;
  cancel)
    l=$(leader); others=$(for s in a b c; do [ $s = "$l" ] || echo $s; done)
    for s in $others; do dc exec -T pg-$s pkill -STOP -f '[w]alreceiver'; done
    app cancel 20 | tee "$out/cancel-app"; app leave
    for s in $others; do dc exec -T pg-$s pkill -CONT -f '[w]alreceiver'; done; wait_healthy 60 && echo "cluster whole"
    same "no commit was reported as done while no standby had it" 0 "$(sed -n 's/^commits acknowledged: \([0-9]*\);.*/\1/p' "$out/cancel-app")"; rm "$out/cancel-app" ;;
  limit)
    dc exec -T client-a python -c "
import os, psycopg, threading, time
def f():
    c = psycopg.connect(f\"host=10.77.100.11 port=6432 user=app password={os.environ['APP_PASSWORD']} dbname=postgres\")
    try: c.execute('SELECT pg_sleep(15)')
    except Exception as e: print(str(e)[:150], flush=True)
ts = [threading.Thread(target=f) for _ in range(40)]
[t.start() for t in ts]; [t.join() for t in ts]" | sort | uniq -c & sleep 10; status_at b | sed -n '/PROBLEMS/,$p'; wait
    dc exec -T pg-c pkill -STOP -x pgdog; sleep 20; for s in a b; do echo "PgDog frozen at c, at $s:"; status_at $s | sed -n '/PROBLEMS/,$p'; done; dc exec -T pg-c pkill -CONT -x pgdog; clean_status ;;
esac
} | tee "$out/$t.txt"
! grep -qE 'FAIL|Traceback|No such file' "$out/$t.txt"
