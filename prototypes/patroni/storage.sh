#!/usr/bin/env bash
# Tests what happens when a part of the backup storage (Garage at A, B and D) is lost. Compares every restored row.
#   storage.sh cut a|b|d      that storage site goes silent; back up, restore, and let it catch up
#   storage.sh garage a       only Garage stops there; Caddy still answers for it
#   storage.sh two            two storage sites are away, then come back
#   storage.sh during         a storage site goes silent in the middle of a full backup and of a restore (1.5 GB)
#   storage.sh retry d        a site goes silent while a backup that pgha started is sending 750 MB; does pgha get it done?
#   storage.sh replace d      a storage site is lost for good; a new empty server takes its place
#   storage.sh back a|b|d     is the storage usable all the time while a site that was silent for 3 minutes comes back?
#   storage.sh one            only the storage at D is left; restore from that one copy, then make it three again
#   storage.sh new            all storage servers stop right after `proto.sh reset`; do they find each other again?
#   storage.sh kill 10        Garage is killed at all three sites at once, 10 times, while changes arrive
set -uo pipefail
. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/check-lib.sh"
t=${1:?}; x=${2:-}; out="$HERE/results/storage"; mkdir -p "$out"
others() { local o; for o in 11 12 13 21 22 31 32 34; do [ $o = "3$(num "$1")" ] || echo $o; done; }
silence() { dc exec -T "host-$1" sh -c "for o in $(others "$1" | xargs); do ip route add blackhole 10.77.100.\$o; done"; }
speak() { dc exec -T "host-$1" sh -c "for o in $(others "$1" | xargs); do ip route del blackhole 10.77.100.\$o; done"; }
G() { local s=$1; shift; dc exec -T "garage-$s" /garage "$@" 2>/dev/null | tr -d '\r'; }
# Garage wants the number of the new layout; `layout show` gives it. Without the new layout, the rest of a test means nothing.
apply_layout() {
  local v; v=$(G "$1" layout show | grep -oE 'apply --version [0-9]+' | grep -oE '[0-9]+$')
  dc exec -T "garage-$1" /garage layout apply --version "${v:-0}" 2>&1 | grep -iE '^error|^caused|new cluster layout' ; sleep 2
  G "$1" layout history | grep -q "^#$v " || { echo "FAIL: the new layout wasn't applied"; exit 1; }
}
# Garage keeps waiting for a dead server until it's told not to. Until then the new server doesn't count for reads, and
# losing one more site makes the storage unavailable (results/storage/replace-d-not-forgotten.txt).
forget_dead() {
  local s=$1; shift; sleep 5; G "$s" layout history | grep -q Draining || return 0 # nothing to forget
  dc exec -T "garage-$s" /garage layout skip-dead-nodes --version "$(G "$s" layout history | awk '/Current/ {print substr($1, 2)}')" "$@" 2>&1 | grep -E 'racker|rror'
}
forgotten() { G "$1" layout history | grep -q 'single live layout' && echo "Garage has finished with the old layout" || { echo "FAIL: Garage still uses the old layout"; G "$1" layout history; }; }
id() { G "$1" node id -q | cut -c1-16; }
blocks() { G "$1" stats | awk -F: '/number of RC entries/ {split($2, a, "("); gsub(/ /, "", a[1]); n = a[1]} /resync queue length/ {q = $2} /resync errors/ {e = $2} END {print n+0, q+0, e+0}'; }
# Files that aren't at all three storage sites, leaving out those that Garage no longer uses: a site that was away can keep
# a few files of deleted backups. Above 20, it's still copying and there is no point in asking about each.
missing() {
  local f h; f=$(docker run --rm $(printf -- '-v pg-anywhere-pat_garage-%s:/g/%s:ro ' a a b b d d) --entrypoint sh pg-anywhere-pat/node -c \
    'for x in a b d; do (cd /g/$x/data; find . -type f); done | sed "s#.*/##; s#\..*##" | sort | uniq -c | awk "\$1 != 3 {print \$2}"') || { echo unknown; return; }
  [ "$(wc -w <<<"$f")" -gt 20 ] && { echo "$f"; return; }
  for h in $f; do [ "$(G a block info "$h" | awk '/^Refcount/ {print $2}')" = 0 ] || echo "$h"; done
}
# Waits until every storage site has the same entries and data files. Garage looks for missing ones by itself every 10
# minutes or so; `garage repair tables` makes it look now. HURRY=no waits for it instead.
caught_up() {
  local s=$SECONDS last= e m=
  while [ $((SECONDS - s)) -lt "${1:-1500}" ]; do
    if [ "${HURRY:-}" != no ] && [ $(((SECONDS - s) / 60)) != "$last" ]; then last=$(((SECONDS - s) / 60)); G d repair -a --yes tables >/dev/null; fi
    e=$(for x in a b d; do G $x stats | awk '$1 ~ /^(object|version|block_ref)$/ {printf "%s ", $2}'; echo; done | sort -u)
    [ "$(wc -l <<<"$e")" = 1 ] && [ -n "$e" ] && m=$(missing) && [ -z "$m" ] && { echo "all three storage sites have the same entries and data after $((SECONDS - s)) s"; return; }
    sleep 3
  done; echo "FAIL: the storage sites differ: entries $(xargs <<<"$e"), $(wc -w <<<"$m") data files missing somewhere"
}
took() { local s; s=$(date +%s%N); "$@"; echo "  took $((($(date +%s%N) - s) / 1000000)) ms"; }
round() { # new rows, a backup and a restore, all with the storage as it is now
  add 1000; echo "sending changes:"; took backed_up; echo "backup:"; took pgha a backup
  add 100; backed_up; local want; want=$(sql "$(leader)" "$fingerprint")
  echo "restore at C:"; took pgha c copy latest | tail -n 2
  same "every row" "$want" "$(copy_sql c "$fingerprint")"; pgha c drop-copy
}
wait_healthy 60 && first_backup || { echo "the cluster isn't whole"; exit 1; }
{
echo "== $t $x, leader $(leader)"
case $t in
  whole) round ;;
  cut) silence "$x"; sleep 3; round; echo "status:"; status_at b | sed -n '/^backups/,$p'; speak "$x"; caught_up; clean_status ;;
  garage) dc stop -t 2 "garage-$x" >/dev/null 2>&1; round; echo "status:"; status_at b | sed -n '/^backups/,$p'; dc start "garage-$x" >/dev/null 2>&1; caught_up; clean_status ;;
  two)
    silence a; silence d; add 1000; sql "$(leader)" "SELECT pg_switch_wal()" >/dev/null; sleep 60
    echo "status:"; status_at b | sed -n '/^backups/,$p'; add 100; want=$(sql "$(leader)" "$fingerprint")
    speak a; speak d; sleep 20; backed_up; clean_status 150; pgha c copy latest | tail -n 1
    same "every row" "$want" "$(copy_sql c "$fingerprint")"; pgha c drop-copy; caught_up ;;
  during)
    l=$(leader); br="pgbackrest --config=/var/lib/postgresql/pgbackrest.conf --stanza=main"
    sql "$l" "CREATE TABLE IF NOT EXISTS big AS SELECT i, encode(sha512(i::text::bytea), 'hex') || encode(sha512((-i)::text::bytea), 'hex') AS t FROM generate_series(1, 5000000) i" >/dev/null; backed_up
    full() { dc exec -T -u postgres "pg-$l" $br --type=full backup 2>&1 | grep -i error; }
    echo "full backup, nothing lost:"; took full
    echo "restore at C, nothing lost:"; took pgha c copy latest | tail -n 2; pgha c drop-copy
    for x in $l d; do [ $x = c ] && x=a
      (sleep 5; silence $x) & echo "full backup, storage at $x lost after 5 s:"; took full; wait; status_at b | sed -n '/^PROBLEMS/,$p'; speak $x; caught_up; clean_status
    done
    (sleep 5; silence a) & echo "restore at C, storage at a lost after 5 s:"; took pgha c copy latest | tail -n 2; wait
    same "rows in the copy" 5000000 "$(copy_sql c "SELECT count(*) FROM big")"; pgha c drop-copy; speak a; caught_up ;;
  retry)
    sql "$(leader)" "DROP TABLE IF EXISTS big2; CREATE TABLE big2 AS SELECT i, encode(sha512(i::text::bytea), 'hex') || encode(sha512((-i)::text::bytea), 'hex') AS t FROM generate_series(1, 5000000) i" >/dev/null; backed_up
    (sleep 8; silence "$x") & echo "pgha backup, storage at $x lost after 8 s:"; dc exec -T pg-b timeout 900 pgha backup 2>&1 | sed 's/^/  /' & s=$SECONDS; wait; echo "  took $((SECONDS - s)) s"
    dc logs --no-log-prefix --since 20m "pg-$(leader)" 2>&1 | grep '^pgha: .*backup' | tail -n 8; pgha a backups | tail -n 4
    pgha c copy latest | tail -n 1; same "rows in the copy" 5000000 "$(copy_sql c "SELECT count(*) FROM big2")"; pgha c drop-copy; speak "$x"; caught_up; clean_status ;;
  back)
    silence "$x"; sleep 180; speak "$x"; ok=0; bad=0; s=$SECONDS
    while [ $((SECONDS - s)) -lt 120 ]; do
      for y in a b c; do a=$(dc exec -T -u postgres "pg-$y" timeout 40 pgbackrest --config=/var/lib/postgresql/pgbackrest.conf --stanza=main info 2>&1)
        grep -q 'status: ok' <<<"$a" && ok=$((ok + 1)) || { bad=$((bad + 1)); echo "at $y after $((SECONDS - s)) s: $(sed -n 2,4p <<<"$a" | xargs)"; }; done
    done; echo "reads while $x came back: $ok worked, $bad failed"; [ $bad = 0 ] || echo "FAIL: a storage site was used before it was ready"; clean_status ;;
  replace)
    old=$(id "$x"); o=$([ "$x" = a ] && echo b || echo a)
    dc rm -sf "https-$x" "garage-$x" >/dev/null 2>&1; docker volume rm "pg-anywhere-pat_garage-$x" >/dev/null
    add 1000; backed_up
    dc up -d "garage-$x" "https-$x" >/dev/null 2>&1; sleep 3; s=$SECONDS
    G "$o" node connect "$(G "$x" node id -q)"; G "$o" layout assign --replace "$old" -z "$x" -c 100G "$(id "$x")"
    apply_layout "$o"; forget_dead "$o"; caught_up; forgotten "$o"; echo "new storage server filled after $((SECONDS - s)) s"
    echo "now without the storage at $o, so the new one is needed:"; silence "$o"; round; speak "$o"; caught_up; clean_status ;;
  one)
    add 1000; backed_up; caught_up; want=$(sql "$(leader)" "$fingerprint"); olda=$(id a); oldb=$(id b)
    dc rm -sf https-a garage-a https-b garage-b >/dev/null 2>&1; docker volume rm pg-anywhere-pat_garage-a pg-anywhere-pat_garage-b >/dev/null
    echo "restore with one copy left:"; pgha c copy latest | tail -n 1
    sed -i 's/^replication_factor.*/&\nconsistency_mode = "degraded"/' "$HERE/run/garage-d.toml"; dc restart garage-d >/dev/null 2>&1; sleep 5
    echo 'the same with consistency_mode = "degraded" at D:'; took pgha c copy latest | tail -n 2
    same "every row" "$want" "$(copy_sql c "$fingerprint")"; pgha c drop-copy
    dc up -d garage-a garage-b https-a https-b >/dev/null 2>&1; sleep 3
    for s in a b; do G d node connect "$(G $s node id -q)"; done
    G d layout assign --replace "$olda" -z a -c 100G "$(id a)"; G d layout assign --replace "$oldb" -z b -c 100G "$(id b)"
    apply_layout d; forget_dead d --allow-missing-data
    sed -i '/^consistency_mode/d' "$HERE/run/garage-d.toml"; dc restart garage-d >/dev/null 2>&1; sleep 5; G d layout history
    caught_up; forgotten d; echo "now without the storage at D:"; silence d; round; speak d; caught_up; clean_status 150 ;;
  new)
    for s in a b d; do echo "$s started: $(docker inspect -f '{{.State.StartedAt}}' pg-anywhere-pat-garage-$s-1 | cut -c1-19)"; done; echo "stopped: $(date -u +%FT%T)"
    dc stop -t 2 garage-a garage-b garage-d >/dev/null 2>&1; dc start garage-a garage-b garage-d >/dev/null 2>&1
    clean_status 150; round ;;
  kill)
    for i in $(seq "${x:-10}"); do
      (for j in 1 2 3 4 5 6; do add 2000; sql "$(leader)" "SELECT pg_switch_wal()" >/dev/null; done) &
      sleep $((RANDOM % 4 + 1)); dc kill garage-a garage-b garage-d >/dev/null 2>&1; dc start garage-a garage-b garage-d >/dev/null 2>&1; wait
    done
    sleep 20; backed_up; clean_status 150; for s in a b d; do echo "$s: blocks, waiting, errors: $(blocks $s)"; dc logs "garage-$s" 2>&1 | grep -ciE "corrupt|malformed|panick" | sed "s/^/  lines about damage in its log: /"; done
    caught_up; want=$(sql "$(leader)" "$fingerprint"); pgha c copy latest | tail -n 1; same "every row" "$want" "$(copy_sql c "$fingerprint")"; pgha c drop-copy ;;
esac
} 2>&1 | tee "$out/$t${x:+-$x}.txt"
! grep -q FAIL "$out/$t${x:+-$x}.txt"
