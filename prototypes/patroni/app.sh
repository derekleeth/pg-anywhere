#!/usr/bin/env bash
# Runs the app of app/ at sites A and B, with simulated users, through one failure. Needs `proto.sh up` first.
#   app.sh up                put the app in the place of the test clients and create its database
#   app.sh run none          no fault
#   app.sh run switch        a planned move of the leader to the other app site
#   app.sh run kill          the leader's server dies, and starts again after FAULT (35) seconds
#   app.sh run site          the leader's whole site is cut off, the app there included
#   app.sh run freeze        the leader's server stops answering, but its network still does
#   app.sh run hang          only Patroni freezes at the leader
#   app.sh run nostandby     both standbys stop receiving, so no commit can be confirmed
# WRITE (65) is how long the users keep going. LOOKUP (write, or read) is explained in app/app.py; GIVE_UP (10) is the seconds
# after which the tuned apps stop waiting for the database. DB_PORT=6432 goes through the connection pool, and READS=standby
# also shows orders from a standby. The leader is at A when a run starts.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
dc() { docker compose --project-directory "$HERE" -f "$HERE/compose.yml" -f "$HERE/compose.app.yml" "$@"; }
shop() { dc exec -T -u postgres "pg-$1" psql -XAt -d shop -c "$2" 2>&1 | tr -d '\r'; }
to_a() { [ "$(leader)" = a ] || { dc exec -T pg-c pgha switch a >/dev/null 2>&1; sleep 5; wait_healthy 60; }; }

case ${1:-} in
  up)
    wait_healthy 60 || { echo "run proto.sh up first"; exit 1; }
    dc build -q client-a && dc up -d --no-deps client-a client-b >/dev/null 2>&1 || exit 1
    sql "$(leader)" "CREATE DATABASE shop OWNER app"
    dc exec -T client-a alembic upgrade head && echo "the app is up"
    ;;
  run)
    what=${2:?}
    LOOKUP=${LOOKUP:-write} GIVE_UP=${GIVE_UP:-10} DB_PORT=${DB_PORT:-5432} READS=${READS:-leader}; export LOOKUP GIVE_UP DB_PORT READS
    name="$(date -u +%H%M%S)-app-$what-$LOOKUP"; [ "$GIVE_UP" = 10 ] || name+="-give-up-$GIVE_UP"; [ $DB_PORT = 5432 ] || name+="-pool"; [ $READS = leader ] || name+="-reads-$READS"; out="$HERE/results/$name"
    wait_healthy 90 && to_a; [ "$(leader)" = a ] || { echo "needs a whole cluster with the leader at A"; exit 1; }
    mkdir -p "$out"
    dc up -d --no-deps --force-recreate -t 1 client-a client-b >/dev/null 2>&1; sleep 5 # every run starts with new apps and empty pools
    for x in a b; do dc exec -T client-$x python load.py "${WRITE:-65}" "$name" "/logs/$name-$x.csv" & done
    sleep 8
    others="b c"; t0=$(now)
    case $what in
      switch) dc exec -T pg-c pgha switch b 2>&1 | grep -i switched ;;
      kill) dc kill pg-a >/dev/null 2>&1 ;;
      site) cut_site a; dc exec -T client-a sh -c 'ip route add blackhole 10.77.100.12; ip route add blackhole 10.77.100.13' ;;
      freeze) dc pause pg-a >/dev/null 2>&1 ;;
      hang) dc exec -T pg-a pkill -STOP -f "$HANG" ;;
      nostandby) for s in $others; do dc exec -T pg-$s pkill -STOP -f '[w]alreceiver'; done ;;
    esac
    [ "$what" = none ] || [ "$what" = switch ] || sleep "${FAULT:-35}"
    before_end=$(now)
    case $what in
      kill) dc start pg-a >/dev/null 2>&1 ;;
      site) heal_site a; dc exec -T client-a sh -c 'ip route del blackhole 10.77.100.12; ip route del blackhole 10.77.100.13' ;;
      freeze) dc unpause pg-a >/dev/null 2>&1 ;;
      hang) dc exec -T pg-a pkill -CONT -f "$HANG" ;;
      nostandby) for s in $others; do dc exec -T pg-$s pkill -CONT -f '[w]alreceiver'; done ;;
    esac
    t1=$(now); healed=no; s0=$SECONDS
    wait_healthy 90 && healed="$((SECONDS - s0)) s"
    wait
    { echo "fault: $what; leader before: a, after: $(leader); fault from $t0 to $t1; whole again after: $healed"
      dc exec -T client-b python check.py "$name" "$t0" "$before_end" "/logs/$name-a.csv" "/logs/$name-b.csv"; } | tr -d '\r' | tee "$out/result.txt"
    ;;
  *) sed -n '2,/^set/{/^set/d;s/^# \{0,1\}//;p;}' "$0" ;;
esac
