#!/usr/bin/env bash
# One failover, with an app writing at sites A and B through five drivers:
#   failover.sh kill        kill the leader's server, start it again 15 s later
#   failover.sh isolate     cut the leader's site off from the other sites for 15 s; its local app keeps trying
#   failover.sh uneven      the same, but one link comes back GAP (3) seconds before the other, the new leader's last
#   failover.sh freeze      freeze the leader's server for 15 s
#   failover.sh hang        freeze only the failover manager at the leader, while its Postgres keeps running (not for pg_replica)
#   failover.sh cut <x> <y> cut only the link between two sites for 15 s
#   failover.sh dead        kill the leader's server and leave it dead for FAULT seconds (default 150)
# WRITE (40) and FAULT (13) change the seconds of writing and of the fault.
# Then waits for the cluster to be whole and looks for every acknowledged write. Takes about a minute.
set -uo pipefail
. "${LIB:-$(dirname "$0")/lib.sh}"
what=${1:?}
[ $what = dead ] && : "${FAULT:=150}" "${WRITE:=185}"
name="$(date -u +%H%M%S)-$what${2:-}${3:-}"
out="$HERE/results/$name"
mkdir -p "$out"
wait_healthy 60 || { echo "the cluster isn't whole"; statuses; exit 1; }
old=$(leader)
echo "== $name: leader is $old"
for x in a b; do
  # Each app lists its local server first. Only the database server of an isolated site is cut off, its app still reaches the
  # other sites; ../patroni/app.sh cuts off both.
  hosts=1,2,3; [ $x = b ] && hosts=2,1,3
  dc exec -T client-$x python /app/writer.py ${WRITE:-40} "/logs/$name-$x.csv" --hosts $hosts ${WRITER_ARGS:-} &
done
sleep 6
others=$(for s in a b c; do [ $s = "$old" ] || echo $s; done)
t0=$(now)
case $what in
  kill | dead) dc kill "pg-$old" >/dev/null 2>&1 ;;
  isolate | uneven) cut_site "$old" ;;
  hang) dc exec -T "pg-$old" pkill -STOP -f "$HANG" ;;
  freeze) dc pause "pg-$old" >/dev/null 2>&1 ;;
  cut) cut_link "$2" "$3" ;;
esac
sleep ${FAULT:-13}
echo "status at the end of the fault:" | tee "$out/status.txt"
statuses "$(echo $others | cut -d" " -f1)" "$old" | tee -a "$out/status.txt"
case $what in
  kill | dead) dc start "pg-$old" >/dev/null 2>&1 ;;
  isolate) heal_site "$old" ;;
  uneven)
    new=$(for s in $others; do [ "$(sql $s 'SELECT pg_is_in_recovery()')" = f ] && echo $s; done)
    dc exec -T "pg-$old" sh -c "$(for s in $others; do [ $s = "$new" ] || echo "ip route del blackhole 10.77.100.1$(num $s); ip route del blackhole 10.77.100.2$(num $s);"; done)"
    sleep "${GAP:-3}"
    dc exec -T "pg-$old" sh -c "ip route del blackhole 10.77.100.1$(num $new); ip route del blackhole 10.77.100.2$(num $new)"
    heal_site "$old" # anything else that cut_site cut, such as a storage site
    ;;
  hang) dc exec -T "pg-$old" pkill -CONT -f "$HANG" ;;
  freeze) dc unpause "pg-$old" >/dev/null 2>&1 ;;
  cut) heal_link "$2" "$3" ;;
esac
t1=$(now)
healed=no; s0=$SECONDS
wait_healthy "${HEAL:-60}" && healed="$((SECONDS - s0)) s"
wait
wait_healthy 3
{
  echo "fault: $what ${2:-} ${3:-}; leader before: $old, after: $(leader); fault from $t0 to $t1; whole again after: $healed"
  dc exec -T client-a python /app/check.py "/logs/$name-a.csv" "/logs/$name-b.csv"
} | tr -d '\r' | tee "$out/result.txt"
for x in a b; do dc cp "client-$x:/logs/$name-$x.csv" "$out/" >/dev/null 2>&1 && gzip -9f "$out/$name-$x.csv"; done
for s in a b c; do site_log $s >"$out/pg-$s.log" 2>/dev/null; done
