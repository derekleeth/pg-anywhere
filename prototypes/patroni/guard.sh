#!/usr/bin/env bash
# Tests the guard, which stops the leader's Postgres when Patroni freezes. Apps write at sites A and B meanwhile.
#   guard.sh once         freeze Patroni at the leader. The guard should start a new one, and Postgres keep running
#   guard.sh hold         freeze every new Patroni there too, for FAULT (35) seconds. Postgres must stop before another site leads
#   guard.sh pgha         the same, with pgha frozen as well, so that nothing starts Patroni again
#   guard.sh short <s>    freeze Patroni for some seconds. Postgres must keep running
#   guard.sh pause <s>    freeze the whole server for some seconds
#   guard.sh wake         freeze the whole server, and wake it at the worst moment: while the others are electing a new leader
#   guard.sh dead         freeze the guard and then Patroni. pgha should start a new guard, which stops Postgres
#   guard.sh crash        kill Patroni and Postgres. The new ones must be left alone
#   guard.sh load <n>     no fault, but n busy processes at the leader. Nothing may be stopped
# At the end it prints what the guard did, how long before the new leader's promotion Postgres had stopped, and lost writes.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
what=${1:?}; n=${2:-}
FAULT=${FAULT:-35}
name="$(date -u +%H%M%S)-guard-$what$n"; out="$HERE/results/$name"
wait_healthy 60 || { echo "the cluster isn't whole"; status_at a; exit 1; }
old=$(leader); others=$(for s in a b c; do [ $s = "$old" ] || echo $s; done)
mkdir -p "$out"
in_old() { dc exec -T "pg-$old" sh -c "$1"; }
since=$(date -u +%Y-%m-%dT%H:%M:%SZ)
started=$(sql "$old" "SELECT pg_postmaster_start_time()")
for x in a b; do
  hosts=1,2,3; [ $x = b ] && hosts=2,1,3
  dc exec -T client-$x python /app/writer.py ${WRITE:-55} "/logs/$name-$x.csv" --hosts $hosts --workers 1 --drivers psycopg,asyncpg,sa-psycopg ${WRITER_ARGS:-} &
done
sleep 5
# Freezes each Patroni as soon as it appears, until the file is gone.
hold='touch /tmp/hold; while [ -e /tmp/hold ]; do pkill -STOP -f "[p]atroni.yml"; sleep 0.1; done; pkill -CONT -f "[p]atroni.yml"'
case $what in
  once) in_old 'pkill -STOP -f "[p]atroni.yml"'; sleep "$FAULT" ;;
  hold) in_old "$hold" & sleep "$FAULT"; in_old 'rm /tmp/hold' ;;
  pgha) in_old 'pkill -STOP -f "[p]gha run"; pkill -STOP -f "[p]atroni.yml"'; sleep "$FAULT"; in_old 'pkill -CONT -f "[p]gha run"' ;;
  short) in_old "pkill -STOP -f '[p]atroni.yml'; sleep $n; pkill -CONT -f '[p]atroni.yml'"; sleep 20 ;;
  pause) dc pause "pg-$old" >/dev/null 2>&1; sleep "$n"; dc unpause "pg-$old" >/dev/null 2>&1; sleep 20 ;;
  wake)
    dc pause "pg-$old" >/dev/null 2>&1
    # The candidates have asked each other how far they are, and still wait up to 2 s for the frozen server's answer.
    timeout 40 sh -c "until docker logs --since $(date -u +%Y-%m-%dT%H:%M:%SZ) $VOLUMES-pg-$(echo $others | cut -d' ' -f1)-1 2>&1 | grep -q 'Got response from'; do sleep 0.1; done"
    sleep "${n:-0.5}"; dc unpause "pg-$old" >/dev/null 2>&1; sleep 20 ;;
  dead) in_old 'pkill -STOP -f "[p]gha guard"'; in_old "$hold" & sleep "$FAULT"; in_old 'rm /tmp/hold' ;;
  crash) in_old 'pkill -KILL -f "[p]atroni.yml"; pkill -KILL -x postgres'; sleep "$FAULT" ;;
  load) in_old "for i in \$(seq $n); do timeout 40 sh -c 'while :; do :; done' & done; wait" ;;
esac
s0=$SECONDS; whole=no; wait_healthy 60 && whole="after $((SECONDS - s0)) s"
wait
log_of() { dc logs -t --no-log-prefix --since "$since" "pg-$1" 2>/dev/null; }
seconds() { date -d "$1" +%s.%3N; }
{
  echo "case: $what $n; leader before: $old, after: $(leader); whole again: $whole"
  [ "$(sql "$old" "SELECT pg_postmaster_start_time()")" = "$started" ] && echo "Postgres at $old kept running" || echo "Postgres at $old was stopped or restarted"
  log_of "$old" | grep -E "pgha: (no sign|Patroni was|the guard|patroni exited)" | cut -c12-
  stop=$(log_of "$old" | grep -m1 "pgha: no sign of life" | cut -d' ' -f1)
  for s in $others; do
    up=$(log_of $s | grep -m1 "promoted self to leader" | cut -d' ' -f1)
    [ -z "$up" ] || echo "$s became leader at ${up:11:12}"
    [ -z "$up" ] || [ -z "$stop" ] || echo "Postgres at $old had stopped $(awk "BEGIN { printf \"%.1f\", $(seconds "$up") - $(seconds "$stop") }") s before that"
  done
  status_at a | grep froze
  dc exec -T client-a python /app/check.py "/logs/$name-a.csv" "/logs/$name-b.csv"
} | tr -d '\r' | tee "$out/result.txt"
for s in a b c; do log_of $s | grep -vE "checkpoint (starting|complete)|the leader with the lock|a secondary, and following" | tail -n 200 >"$out/pg-$s.log"; done
