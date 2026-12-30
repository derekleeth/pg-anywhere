#!/usr/bin/env bash
# What a leader failure does to an Alembic migration. Needs `app.sh up` first.
#   migrate.sh together      two app instances start and migrate at the same moment, 5 times for each kind of lock in
#                            app/migrations/env.py
#   migrate.sh transaction   the leader dies in the middle of a migration that runs in a transaction
#   migrate.sh index         the leader dies in the middle of CREATE INDEX CONCURRENTLY
#   migrate.sh compat        app/compat.py against the bundle, and against a plain PostgreSQL 19
set -uo pipefail
. "$(dirname "$0")/lib.sh"
dc() { docker compose --project-directory "$HERE" -f "$HERE/compose.yml" -f "$HERE/compose.app.yml" "$@"; }
DB=migrate
db() { dc exec -T -u postgres "pg-$(leader)" psql -XAt -d $DB -c "$1" 2>&1 | tr -d '\r'; }
fresh() { sql "$(leader)" "DROP DATABASE IF EXISTS $DB WITH (FORCE)" >/dev/null; sql "$(leader)" "CREATE DATABASE $DB OWNER app" >/dev/null; [ "${DB_PORT:-5432}" = 5432 ] || sleep 12; } # until the pool knows it
alembic() { local x=$1 e=(); shift; while [[ "$1" = *=* ]]; do e+=(-e "$1"); shift; done; dc exec -T -e DB_NAME=$DB "${e[@]}" "client-$x" timeout 120 alembic "$@" 2>&1 | tr -d '\r'; }
error() { grep -E '^(sqlalchemy|psycopg|alembic)[a-z_.]*\.[A-Za-z]+:' | tail -n 1 | cut -c1-200; }
rows() { db "INSERT INTO orders (ref) SELECT 'r' || i FROM generate_series(1, ${1}) i" >/dev/null; }
state() { echo "  version $(db 'SELECT version_num FROM alembic_version'), column note: $(db "SELECT count(*) FROM pg_attribute WHERE attrelid = 'orders'::regclass AND attname = 'note' AND NOT attisdropped"), index: $(db "SELECT CASE WHEN indisvalid THEN 'valid' ELSE 'INVALID' END FROM pg_index WHERE indexrelid = to_regclass('orders_created')")"; }
kill_leader() { old=$(leader); echo "leader $old killed"; dc kill "pg-$old" >/dev/null 2>&1; }
new_leader() { local t=$SECONDS; until l=$(leader); do sleep 1; done; echo "new leader $l after $((SECONDS - t)) s"; }

case ${1:-} in
  together)
    wait_healthy 90 || exit 1
    for lock in no wait try; do
      failed=0; tmp=$(mktemp -d)
      for i in 1 2 3 4 5; do
        fresh
        alembic a LOCK=$lock SLOW=2 upgrade head >"$tmp/a" & alembic b LOCK=$lock SLOW=2 upgrade head >"$tmp/b" & wait
        for x in a b; do grep -q Error "$tmp/$x" && { failed=$((failed + 1)); echo "  $(error <"$tmp/$x")"; }; done
        [ "$(db 'SELECT version_num FROM alembic_version')" = 0003 ] || echo "  NOT MIGRATED"
      done
      echo "lock=$lock: in 5 starts of two instances, $failed failed"; rm -r "$tmp"
    done ;;
  transaction)
    wait_healthy 90 || exit 1; fresh
    alembic b upgrade 0001 >/dev/null; rows 200000; echo "before:"; state
    tmp=$(mktemp); alembic b SLOW=15 upgrade 0002 >"$tmp" &
    sleep 8; kill_leader; new_leader; wait
    echo "Alembic said: $(error <"$tmp")"; echo "after:"; state
    alembic b upgrade 0002 | grep -E "Error" ; echo "after running it again:"; state
    dc start "pg-$old" >/dev/null 2>&1; wait_healthy 90 && echo "whole again"; rm "$tmp" ;;
  index)
    wait_healthy 90 || exit 1; fresh
    alembic b upgrade 0002 >/dev/null; rows 200000; echo "before:"; state
    # An open transaction makes CREATE INDEX CONCURRENTLY wait, so that the failure hits the middle of it.
    dc exec -T -u postgres "pg-$(leader)" psql -Xqd $DB -c "BEGIN; UPDATE orders SET note = 'x' WHERE id = 1; SELECT pg_sleep(60)" >/dev/null 2>&1 &
    sleep 2; tmp=$(mktemp); alembic b SAFE=0 upgrade 0003 >"$tmp" &
    sleep 6; echo "during:"; state; kill_leader; new_leader; wait
    echo "Alembic said: $(error <"$tmp")"; echo "after:"; state
    echo "running it again: $(alembic b SAFE=0 upgrade 0003 | error)"; state
    alembic b SAFE=1 upgrade 0003 | grep Error; echo "after a version that first drops what is left:"; state
    dc start "pg-$old" >/dev/null 2>&1; wait_healthy 90 && echo "whole again"; rm "$tmp" ;;
  compat)
    wait_healthy 90 || exit 1; fresh
    dc exec -T -e DB_NAME=$DB client-a python compat.py | tr -d '\r'
    docker run -d --rm --name pg-anywhere-pat-pg19 --network pg-anywhere-pat_wan --ip 10.77.100.41 -e POSTGRES_USER=app -e POSTGRES_PASSWORD="$APP_PASSWORD" -e POSTGRES_DB=$DB postgres:19 >/dev/null
    until docker exec pg-anywhere-pat-pg19 pg_isready -qh 127.0.0.1; do sleep 0.5; done
    dc exec -T -e DB_NAME=$DB -e DB_HOSTS=10.77.100.41 -e PGSSLMODE=disable client-a python compat.py | tr -d '\r'
    docker stop pg-anywhere-pat-pg19 >/dev/null ;;
  *) sed -n '2,/^set/{/^set/d;s/^# \{0,1\}//;p;}' "$0" ;;
esac
