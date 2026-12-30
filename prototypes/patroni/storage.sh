#!/usr/bin/env bash
# Tests what happens when a part of the backup storage is lost. It runs at A and B, beside the database, and at D, which
# has nothing else. Compares every restored row.
#   storage.sh whole          nothing is lost, for comparison
#   storage.sh cut a|b|d      that whole site goes silent; back up, restore, and let it catch up
#   storage.sh garage a       only Garage freezes there; Caddy still answers for it
#   storage.sh two            the storage at D and the whole site A are away, then come back
#   storage.sh during         a site goes silent in the middle of a full backup and of a restore (1.5 GB)
#   storage.sh retry d        a site goes silent while a backup that pgha started is sending 750 MB; does pgha get it done?
#   storage.sh replace d|b    a server is lost for good with all its disks; a new empty one starts with the same file
#   storage.sh back a|b|d     can the other sites use the storage all the time while one that was silent for 3 minutes returns?
#   storage.sh one            only the storage at D is left; new empty servers come one after the other
#   storage.sh new            all storage servers are killed right after `proto.sh reset`; do they find each other again?
#   storage.sh kill 10        Garage is killed at all three sites at once, 10 times, while changes arrive
set -uo pipefail
. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/check-lib.sh"
t=${1:?}; x=${2:-}; out="$HERE/results/storage"; mkdir -p "$out"
silence() { cut_site "$1"; }
speak() { heal_site "$1"; }
settled() { # a leader outside the silent site $1 that accepts writes
  local i l; for i in $(seq 60); do for l in a b c; do [ $l != "$1" ] && [ "$(sql $l "SELECT NOT pg_is_in_recovery()")" = t ] && { L=$l; return; }; done; sleep 1; done; echo "FAIL: no leader"; }
leader() { [ -n "${L:-}" ] && echo "$L" || command_leader; }
command_leader() { local s; for s in a b c; do [ "$(sql $s "SELECT NOT pg_is_in_recovery() AND current_setting('default_transaction_read_only') = 'off'")" = t ] && { echo $s; return; }; done; return 1; }
away() { silence "$1"; settled "$1"; }
home() { speak "$1"; L=; wait_healthy 120 || echo "FAIL: the database isn't whole"; }
# Files that aren't at all three storage sites, leaving out those that Garage no longer uses: a site that was away can keep
# a few files of deleted backups. Above 150, it's still copying and there is no point in asking about each.
missing() {
  local f h; f=$(docker run --rm $(printf -- '-v pg-anywhere-pat_store-%s:/g/%s:ro ' a a b b d d) --entrypoint sh pg-anywhere-pat/node -c \
    'for x in a b d; do (cd /g/$x/data; find . -type f); done | sed "s#.*/##; s#\..*##" | sort | uniq -c | awk "\$1 != 3 {print \$2}"') || { echo unknown; return; }
  [ "$(wc -w <<<"$f")" -gt 150 ] && { echo "$f"; return; }
  dc exec -T pg-a sh -c 'for h; do echo "$h $(garage -c /run/pgha-storage/garage.toml block info "$h" 2>/dev/null | grep ^Refcount | tr -dc 0-9)"; done' sh $f | tr -d '\r' >"$HERE/run/differing"
  awk '$2 != "0" {print $1}' "$HERE/run/differing"
}
# Waits until every storage site has the same entries and data files. Nothing here helps Garage or pgha with that.
caught_up() {
  local s=$SECONDS e m=; : >"$HERE/run/differing"
  while [ $((SECONDS - s)) -lt "${1:-1500}" ]; do
    e=$(for y in a b d; do garage $y stats | awk '$1 ~ /^(object|version|block_ref)$/ {printf "%s ", $2}'; echo; done | sort -u)
    [ "$(wc -l <<<"$e")" = 1 ] && [ -n "$e" ] && m=$(missing) && [ -z "$m" ] && {
      echo "all three storage sites have the same entries and data after $((SECONDS - s)) s$([ -s "$HERE/run/differing" ] && echo ", besides $(wc -l <"$HERE/run/differing") files that no backup uses any more")"; return; }
    sleep 3
  done; echo "FAIL: the storage sites differ: entries $(xargs <<<"$e"), $(wc -w <<<"$m") data files missing somewhere"
}
took() { local s; s=$(date +%s%N); "$@"; echo "  took $((($(date +%s%N) - s) / 1000000)) ms"; }
round() { # new rows, a backup and a restore, all with the storage as it is now
  local by=a; [ "${L:-}" = "" ] || by=$L
  add 1000; echo "sending changes:"; took backed_up; echo "backup:"; took pgha $by backup
  add 100; backed_up; local want; want=$(sql "$(leader)" "$fingerprint")
  echo "restore at C:"; took pgha c copy latest | tail -n 2
  same "every row" "$want" "$(copy_sql c "$fingerprint")"; pgha c drop-copy
}
says() { echo "status:"; status_at c | sed -n '/^backups/,$p'; }
lose() { local v; for v in "$@"; do dc rm -sf "pg-$v" >/dev/null 2>&1; docker volume rm "pg-anywhere-pat_store-$v" $([ $v = d ] || [ -n "${KEEP_DB:-}" ] || echo "pg-anywhere-pat_pg-$v") >/dev/null || echo "FAIL: volumes of $v"; done; }
filled() { local i; for i in $(seq 1500); do dc logs --no-log-prefix "pg-$1" 2>&1 | grep -q "has a full copy of the backups" && return; sleep 1; done; echo "FAIL: $1 wasn't filled"; }
wait_healthy 60 && first_backup || { echo "the cluster isn't whole"; exit 1; }
{
echo "== $t $x, leader $(leader)"
case $t in
  whole) round ;;
  cut) away "$x"; round; says; home "$x"; caught_up; clean_status ;;
  garage) dc exec -T "pg-$x" pkill -STOP -x garage; round; says; dc exec -T "pg-$x" pkill -CONT -x garage; caught_up; clean_status ;;
  two)
    silence d; away a; add 1000; sql "$(leader)" "SELECT pg_switch_wal()" >/dev/null; sleep 60; says; add 100; want=$(sql "$(leader)" "$fingerprint")
    speak d; home a; sleep 20; backed_up; clean_status 150; pgha c copy latest | tail -n 1
    same "every row" "$want" "$(copy_sql c "$fingerprint")"; pgha c drop-copy; caught_up ;;
  during)
    l=$(leader); y=$([ "$l" = a ] && echo b || echo a); br="pgbackrest --config=/var/lib/postgresql/pgbackrest.conf --stanza=main"
    sql "$l" "CREATE TABLE IF NOT EXISTS big AS SELECT i, encode(sha512(i::text::bytea), 'hex') || encode(sha512((-i)::text::bytea), 'hex') AS t FROM generate_series(1, 5000000) i" >/dev/null; backed_up
    full() { dc exec -T -u postgres "pg-$l" $br --type=full backup 2>&1 | grep -i error; }
    echo "full backup, nothing lost:"; took full
    echo "restore at C, nothing lost:"; took pgha c copy latest | tail -n 2; pgha c drop-copy
    for x in $y d; do
      (sleep 5; silence $x) & echo "full backup, site $x lost after 5 s:"; took full; wait; says; home $x; caught_up; clean_status
    done
    (sleep 5; silence $y) & echo "restore at C, site $y lost after 5 s:"; took pgha c copy latest | tail -n 2; wait
    same "rows in the copy" 5000000 "$(copy_sql c "SELECT count(*) FROM big")"; pgha c drop-copy; home $y; caught_up ;;
  retry)
    l=$(leader); sql "$l" "DROP TABLE IF EXISTS big2; CREATE TABLE big2 AS SELECT i, encode(sha512(i::text::bytea), 'hex') || encode(sha512((-i)::text::bytea), 'hex') AS t FROM generate_series(1, 5000000) i" >/dev/null; backed_up
    (sleep 8; silence "$x") & echo "pgha backup, site $x lost after 8 s:"; dc exec -T pg-c timeout 900 pgha backup 2>&1 | sed 's/^/  /' & s=$SECONDS; wait; echo "  took $((SECONDS - s)) s"
    pgha "$l" backups | tail -n 4; pgha c copy latest | tail -n 1; same "rows in the copy" 5000000 "$(copy_sql c "SELECT count(*) FROM big2")"; pgha c drop-copy; home "$x"; caught_up; clean_status ;;
  back)
    silence "$x"; sleep 180; speak "$x"; ok=0; bad=0; s=$SECONDS
    while [ $((SECONDS - s)) -lt 120 ]; do
      for y in a b c; do [ $y = "$x" ] && continue; a=$(dc exec -T -u postgres "pg-$y" timeout 40 pgbackrest --config=/var/lib/postgresql/pgbackrest.conf --stanza=main info 2>&1)
        grep -q 'status: ok' <<<"$a" && ok=$((ok + 1)) || { bad=$((bad + 1)); echo "at $y after $((SECONDS - s)) s: $(sed -n 2,4p <<<"$a" | xargs)"; }; done
    done; echo "reads while $x came back: $ok worked, $bad failed"; [ $bad = 0 ] || echo "FAIL: a storage site was used before it was ready"; clean_status 150 ;;
  replace)
    [[ "$x" = [abd] ]] || { echo "which site? a, b or d"; exit 1; }
    o=$([ "$x" = a ] && echo b || echo a); lose "$x"; settled "$x"; L=; for i in $(seq 60); do leader >/dev/null && break; sleep 1; done
    # A request that Garage was sending to the dead server can hang for 5 minutes. A new server that comes sooner than that
    # is filled only afterwards (HASTE=1).
    add 1000; backed_up; [ -n "${HASTE:-}" ] || sleep 330; s=$SECONDS; dc up -d "pg-$x" >/dev/null 2>&1; sleep 12; says
    echo "restore while the new server is being filled:"; want=$(sql "$(leader)" "$fingerprint"); pgha c copy latest | tail -n 1; same "every row" "$want" "$(copy_sql c "$fingerprint")"; pgha c drop-copy
    filled "$x"; echo "pgha says full after about $((SECONDS - s)) s"; caught_up 60; clean_status 150
    echo "now without site $o, so the new one is needed:"; away "$o"; round; home "$o"; caught_up; clean_status ;;
  one)
    add 1000; backed_up; caught_up; KEEP_DB=1 lose b a; L=
    sleep 330; echo "a new storage server at A, none at B:"; dc up -d pg-a >/dev/null 2>&1; for i in $(seq 90); do leader >/dev/null && break; sleep 1; done; sleep 15; says
    add 100; echo "sending changes:"; took backed_up; want=$(sql "$(leader)" "$fingerprint"); echo "restore at C:"; took pgha c copy latest | tail -n 2
    same "every row" "$want" "$(copy_sql c "$fingerprint")"; pgha c drop-copy
    s=$SECONDS; dc up -d pg-b >/dev/null 2>&1; filled a; filled b; echo "both full after $((SECONDS - s)) s"; wait_healthy 120; caught_up 60; clean_status 150
    echo "now without D:"; away d; round; home d; caught_up; clean_status 150 ;;
  new)
    for s in a b d; do echo "$s started: $(docker inspect -f '{{.State.StartedAt}}' pg-anywhere-pat-pg-$s-1 | cut -c1-19)"; done; echo "killed: $(date -u +%FT%T)"
    dc kill pg-a pg-b pg-d >/dev/null 2>&1; dc start pg-a pg-b pg-d >/dev/null 2>&1; wait_healthy 120; clean_status 150; round ;;
  kill)
    for i in $(seq "${x:-10}"); do
      (for j in 1 2 3 4 5 6; do add 2000; sql "$(leader)" "SELECT pg_switch_wal()" >/dev/null; done) &
      sleep $((RANDOM % 4 + 1)); for s in a b d; do dc exec -T pg-$s pkill -KILL -x garage & done; wait
    done
    sleep 20; backed_up; clean_status 150; for s in a b d; do echo "$s: starts after a kill: $(dc logs "pg-$s" 2>&1 | grep -c 'garage exited with'), lines about damage in its log: $(dc logs "pg-$s" 2>&1 | grep 'garage:' | grep -ciE "corrupt|malformed|panick")"; done
    caught_up; want=$(sql "$(leader)" "$fingerprint"); pgha c copy latest | tail -n 1; same "every row" "$want" "$(copy_sql c "$fingerprint")"; pgha c drop-copy ;;
esac
} 2>&1 | tee "$out/$t${x:+-$x}.txt"
! grep -q FAIL "$out/$t${x:+-$x}.txt"
