#!/usr/bin/env bash
# In a client container: runs one benchmark case and leaves the raw output in /out.
#
#   case.sh <workload> <clients> <seconds> <leader host> <local replica host>
#
# summary.csv columns: script,transactions,tps,p50_ms,p95_ms,p99_ms,max_ms,failed
set -euo pipefail

workload=$1 clients=$2 seconds=$3 leader=$4 replica=$5
rm -rf /out && mkdir -p /out && cd /out
threads=$((clients < 4 ? clients : 4))

# bench <name> <host> <pgbench -f arguments...>
bench() {
  local name=$1 host=$2
  shift 2
  # --max-tries=1: a failed transaction is counted, never retried.
  pgbench -n -M prepared -c "$clients" -j "$threads" -T "$seconds" --max-tries=1 -l --log-prefix="$name" \
    -h "$host" -U postgres "$@" postgres >"$name.txt" 2>"$name.err"
}

# summarize <name> <script number in pgbench's log> <label>
# Percentiles come from every transaction's latency (nearest rank), not from pgbench's averages.
summarize() {
  local failed
  failed=$(awk '/^number of failed transactions/ { print $5; exit }' "$1.txt")
  cat "$1".[0-9]* | awk -v s="$2" '$4 == s && $3 ~ /^[0-9]+$/ { print $3 }' | sort -n |
    awk -v label="$3" -v secs="$seconds" -v failed="${failed:-0}" '
      function pct(p,  i) { i = int(n * p); if (i < n * p) i++; return v[i] / 1000 }
      { v[++n] = $1 }
      END {
        if (!n) { print "case: no transactions for " label > "/dev/stderr"; exit 1 }
        printf "%s,%d,%.1f,%.2f,%.2f,%.2f,%.2f,%s\n", label, n, n / secs, pct(.5), pct(.95), pct(.99), v[n] / 1000, failed
      }' >>summary.csv
}

w=/workloads
case $workload in
  w1 | tx1 | tx5 | tx20)
    bench "$workload" "$leader" -f "$w/$workload.sql"
    summarize "$workload" 0 "$workload"
    ;;
  mixed) # 80% reads, 20% writes, all on the leader: an app with no read routing
    bench mixed "$leader" -f "$w/read.sql@80" -f "$w/tx1.sql@20"
    summarize mixed 0 mixed-read
    summarize mixed 1 mixed-write
    ;;
  split) # reads on the local replica while writes go to the leader: what read routing could give
    bench read "$replica" -f "$w/read.sql" &
    reader=$!
    bench write "$leader" -f "$w/tx1.sql"
    wait "$reader"
    summarize read 0 split-read
    summarize write 0 split-write
    ;;
  *) echo "case: unknown workload $workload" >&2; exit 1 ;;
esac

# One compressed file per run instead of one per thread.
for name in *.txt; do
  name=${name%.txt}
  cat "$name".[0-9]* | gzip -9 >"$name.log.gz"
  rm "$name".[0-9]*
  [ -s "$name.err" ] || rm "$name.err"
done
