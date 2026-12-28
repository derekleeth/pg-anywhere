#!/usr/bin/env bash
# The pg-anywhere benchmark (bench/README.md, docs/benchmark-plan.md). Works in bash on Linux and macOS, and in
# Git Bash on Windows with Docker Desktop.
#
#   bench.sh doctor      check Docker, and that containers can delay traffic with tc netem
#   bench.sh smoke       the smallest useful run (about 2 minutes after the first build): 30 ms, 1 and 3 round-trip writes
#   bench.sh matrix      the full plan (about 50 minutes); --quick skips most workloads (about 8 minutes)
#   bench.sh run         one set of cases, chosen with the options below
#   bench.sh cancel      show what a canceled commit does while the standbys are unreachable
#   bench.sh up | down   start the containers, or remove them and their data
#   bench.sh ps | logs | psql [node]
#
# Options for run (lists are comma separated):
#   --rtt 30             round trip between sites in ms; 0 means no added delay
#   --sites <list>       instead of --rtt: four sites with a different round trip between each pair, in ms, in the
#                        order AB,AC,AD,BC,BD,CD. The leader is at A. Clients a to d
#   --mode async,quorum  async replication, or quorum: ANY 1 of the standbys
#   --client a,b         a: beside the leader. b (and c, d with --sites): at a remote site
#   --workload tx1       w1, tx1, tx5, tx20, mixed, split (bench/workloads; split needs client b)
#   --clients 8          connections
#   --seconds 10         length of each case
#   --label name         added to the result folder's name
set -euo pipefail

# Git Bash: Docker wants D:/... paths (pwd -W), and container paths like /out left alone.
BENCH_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && { pwd -W 2>/dev/null || pwd; })
export MSYS_NO_PATHCONV=1

compose() { docker compose --project-directory "$BENCH_DIR" -f "$BENCH_DIR/compose.yml" "$@"; }
in_node() { compose exec -T "$@"; }
leader_sql() { in_node pg-a psql -X -q -At -v ON_ERROR_STOP=1 -U postgres -c "$1"; }
die() {
  echo "bench: $*" >&2
  exit 1
}

NODES=(pg-a pg-b pg-c client-a client-b)
SITES='' STANDBYS=2

# Sets leader_host and replica_host for a client. a reaches the leader over site_a's own network, b over the wan.
hosts_for() {
  case $1 in
    a) leader_host=10.77.1.10 replica_host=10.77.1.10 ;;
    b) leader_host=10.77.100.11 replica_host=10.77.2.10 ;;
    c) leader_host=10.77.100.11 replica_host=10.77.3.10 ;;
    d) leader_host=10.77.100.11 replica_host=10.77.4.10 ;;
    *) die "unknown client $1" ;;
  esac
}

need_env() {
  [ -f "$BENCH_DIR/.env" ] && return
  local a b
  a=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
  b=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
  sed -e "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$a/" -e "s/^REPLICATION_PASSWORD=.*/REPLICATION_PASSWORD=$b/" \
    "$BENCH_DIR/.env.example" >"$BENCH_DIR/.env"
  echo "bench: made bench/.env with random passwords"
}

cmd_doctor() {
  docker version --format 'Docker {{.Server.Version}} ({{.Server.Os}}/{{.Server.Arch}})' || die "Docker isn't running"
  docker compose version || die "docker compose (v2) is missing"
  need_env
  compose build pg-a
  docker run --rm --cap-add NET_ADMIN --entrypoint sh pg-anywhere-bench/node \
    -c 'tc qdisc add dev lo root netem delay 5ms' ||
    die "containers can't use tc netem here (the kernel lacks sch_netem), so only --rtt 0 works"
  echo "bench: ready"
}

cmd_up() {
  need_env
  if [ -n "$SITES" ]; then
    compose --profile sites up -d --build --wait
  else
    [ -z "$(compose --profile sites ps -q pg-d)" ] || die "the fourth site is still running (run: bench.sh down)"
    compose up -d --build --wait
  fi
}

check_rtt() { # <measured> <asked for>
  awk -v got="$1" -v want="$2" 'BEGIN { exit !(got != "" && got >= want * 0.95 && got <= want * 1.1 + 3) }' ||
    die "asked for a $2 ms round trip but measured ${1:-nothing} ms"
}

site_number() { case $1 in a) echo 1 ;; b) echo 2 ;; c) echo 3 ;; d) echo 4 ;; esac; }

# The round trip between two sites, from --sites.
site_rtt() {
  local field
  case $1$2 in
    ab | ba) field=1 ;; ac | ca) field=2 ;; ad | da) field=3 ;;
    bc | cb) field=4 ;; bd | db) field=5 ;; cd | dc) field=6 ;;
    *) echo 0; return ;;
  esac
  cut -d, -f"$field" <<<"$SITES"
}

# Sets the round trip between each pair of sites, and checks it from both sides' Postgres nodes and clients.
set_sites() {
  local x y args want got
  for x in a b c d; do
    args=()
    for y in a b c d; do
      [ "$x" = "$y" ] || args+=("$(site_rtt "$x" "$y")" "$(site_number "$y")")
    done
    in_node "pg-$x" net.sh sites "${args[@]}" || die "can't set the delays on pg-$x"
    in_node "client-$x" net.sh sites "${args[@]}" || die "can't set the delays on client-$x"
  done
  SITE_RTTS=''
  for x in a b c d; do
    for y in a b c d; do
      [ "$x" = "$y" ] && continue
      want=$(site_rtt "$x" "$y")
      got=$(in_node "client-$x" net.sh rtt "10.77.100.1$(site_number "$y")" | tr -d '\r')
      check_rtt "$got" "$want"
      SITE_RTTS+="client-$x pg-$y $got"$'\n'
      got=$(in_node "pg-$x" net.sh rtt "10.77.100.1$(site_number "$y")" | tr -d '\r')
      check_rtt "$got" "$want"
      SITE_RTTS+="pg-$x pg-$y $got"$'\n'
    done
  done
  STANDBY_RTT=$(awk '$1 == "pg-a" { print $3 }' <<<"$SITE_RTTS" | sort -n | head -1)
  echo "bench: four sites, $SITES ms (AB,AC,AD,BC,BD,CD); nearest standby measured at $STANDBY_RTT ms"
}

# Sets the round trip between sites, and checks it by measuring.
set_rtt() {
  local rtt=$1 node
  for node in "${NODES[@]}"; do
    in_node "$node" net.sh delay "$rtt" || die "can't set the delay on $node (try: bench.sh doctor)"
  done
  CLIENT_RTT=$(in_node client-b net.sh rtt 10.77.100.11 | tr -d '\r')
  STANDBY_RTT=$(in_node pg-b net.sh rtt 10.77.100.11 | tr -d '\r')
  check_rtt "$CLIENT_RTT" "$rtt"
  check_rtt "$STANDBY_RTT" "$rtt"
  echo "bench: round trip $rtt ms (measured: remote client $CLIENT_RTT ms, standby $STANDBY_RTT ms)"
}

set_mode() {
  local names want i standbys='site_b, site_c'
  [ -z "$SITES" ] || standbys+=', site_d'
  case $1 in
    async) names='' want=async ;;
    quorum) names="ANY 1 ($standbys)" want=quorum ;;
    *) die "unknown mode $1 (async or quorum)" ;;
  esac
  in_node pg-a psql -X -q -v ON_ERROR_STOP=1 -U postgres \
    -c "ALTER SYSTEM SET synchronous_standby_names = '$names'" -c "SELECT pg_reload_conf()" >/dev/null
  for ((i = 0; i < 60; i++)); do
    [ "$(leader_sql "SELECT count(*) FROM pg_stat_replication WHERE state = 'streaming' AND sync_state = '$want'" | tr -d '\r')" = "$STANDBYS" ] &&
      return
    sleep 1
  done
  die "the standbys didn't all reach state '$want'"
}

# Every case starts from a fresh checkpoint with every standby caught up.
settle() {
  local i
  leader_sql "CHECKPOINT" >/dev/null
  for ((i = 0; i < 120; i++)); do
    [ "$(leader_sql "SELECT count(*) FROM pg_stat_replication WHERE pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) < 1024" | tr -d '\r')" = "$STANDBYS" ] &&
      return
    sleep 1
  done
  die "a standby didn't catch up within 2 minutes"
}

write_environment() {
  {
    echo "date_utc: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "command: bench.sh $COMMAND_LINE"
    echo "git: $(git -C "$BENCH_DIR" rev-parse --short HEAD 2>/dev/null || echo none)$(git -C "$BENCH_DIR" diff --quiet HEAD -- 2>/dev/null || echo ' (with local changes)')"
    echo "host: $(uname -s)"
    docker info --format 'docker: {{.ServerVersion}} on {{.OperatingSystem}}
kernel: {{.KernelVersion}}
cpus_for_docker: {{.NCPU}}
memory_for_docker_bytes: {{.MemTotal}}'
    echo "cpu: $(in_node pg-a sh -c "grep -m1 'model name' /proc/cpuinfo | cut -d: -f2 | xargs" | tr -d '\r')"
    echo "postgres: $(leader_sql "SELECT version()" | tr -d '\r')"
    echo "settings:"
    leader_sql "SELECT '  ' || name || ': ' || current_setting(name) FROM pg_settings WHERE name IN ('fsync',
      'full_page_writes', 'synchronous_commit', 'shared_buffers', 'max_connections', 'wal_sync_method') ORDER BY name" | tr -d '\r'
  } >"$1/environment.txt"
}

CSV_HEADER=rtt_ms,client_rtt_measured_ms,standby_rtt_measured_ms,mode,client,workload,clients,seconds,script,transactions,tps,p50_ms,p95_ms,p99_ms,max_ms,failed,replay_lag_max_ms,replay_lag_max_bytes

run_case() { # <result folder> <rtt> <mode> <client> <workload>
  local out=$1 rtt=$2 mode=$3 client=$4 workload=$5
  local name="rtt$rtt-$mode-$client-$workload" sampler lag line leader_host replica_host
  local dir="$out/raw/$name"
  hosts_for "$client"
  mkdir -p "$dir"
  settle
  in_node pg-a lag.sh "$SECONDS_PER_CASE" >"$dir/lag.csv" &
  sampler=$!
  in_node "client-$client" case.sh "$workload" "$CLIENTS" "$SECONDS_PER_CASE" "$leader_host" "$replica_host" ||
    { compose cp "client-$client:/out/." "$dir" >/dev/null 2>&1 || true; die "case $name failed; its output is in $dir"; }
  wait "$sampler"
  compose cp "client-$client:/out/." "$dir" >/dev/null 2>&1 || die "can't copy the results of $name"
  lag=$(awk -F, 'NR > 1 { sub(/\r$/, ""); if ($5 + 0 > ms) ms = $5 + 0; if ($4 + 0 > b) b = $4 + 0 } END { printf "%.1f,%d", ms, b }' "$dir/lag.csv")
  while IFS= read -r line; do
    line=$rtt,$CLIENT_RTT,$STANDBY_RTT,$mode,$client,$workload,$CLIENTS,$SECONDS_PER_CASE,${line%$'\r'},$lag
    echo "$line" >>"$out/results.csv"
    awk -F, '{ printf "  %3s ms  %-6s  client %s  %-11s  p50 %8.1f  p95 %8.1f  p99 %8.1f ms  %8.1f/s\n", $1, $4, $5, $9, $12, $13, $14, $11 }' <<<"$line"
  done <"$dir/summary.csv"
}

# A Markdown table of a result folder's measurements.
write_report() {
  {
    echo "# Benchmark $(basename "$1")"
    echo
    echo "Measured, not estimated. All sites are simulated on one machine, so throughput and disk speed say more about"
    echo "that machine than about real servers. The machine is described in [environment.txt](environment.txt)."
    echo
    echo "- **Client a** is beside the leader. The others are at remote sites."
    if [ -n "$SITES" ]; then
      echo "- Four sites, with round trips of $SITES ms (AB, AC, AD, BC, BD, CD). The leader is at A."
      echo "- **Round trip** below is from the client's site to the leader. Measured pairs: [site-rtts.txt](site-rtts.txt)."
    fi
    echo "- **quorum** waits for one of $STANDBYS standbys (\`ANY 1\`). **async** doesn't wait."
    echo "- Lag is the highest seen on any standby, sampled twice a second."
    echo "- With fewer than about 1,000 transactions, p99 is only a few samples: read it as rough."
    echo
    echo "| Round trip | Mode | Client | Script | Transactions | p50 ms | p95 ms | p99 ms | Tx/s | Failed | Max lag ms |"
    echo "| ---: | :--- | :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |"
    awk -F, 'NR > 1 { printf "| %s ms | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |\n", $1, $4, $5, $9, $10, $12, $13, $14, $11, $16, $17 }' "$1/results.csv"
  } >"$1/README.md"
}

RTTS=30 MODES=async,quorum WHERE='' WORKLOADS=tx1 CLIENTS=8 SECONDS_PER_CASE=10 LABEL=run

cmd_run() {
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || die "$1 needs a value"
    case $1 in
      --rtt) RTTS=$2 ;;
      --sites) SITES=$2 STANDBYS=3 ;;
      --mode) MODES=$2 ;;
      --client) WHERE=$2 ;;
      --workload) WORKLOADS=$2 ;;
      --clients) CLIENTS=$2 ;;
      --seconds) SECONDS_PER_CASE=$2 ;;
      --label) LABEL=$2 ;;
      *) die "unknown option $1" ;;
    esac
    shift 2
  done
  [[ $CLIENTS =~ ^[1-9][0-9]*$ && $SECONDS_PER_CASE =~ ^[1-9][0-9]*$ ]] || die "--clients and --seconds are whole numbers"
  if [ -n "$SITES" ]; then
    [[ $SITES =~ ^[0-9.]+(,[0-9.]+){5}$ ]] || die "--sites needs six round trips: AB,AC,AD,BC,BD,CD"
  else
    case ${WHERE:-a} in *[cd]*) die "clients c and d need --sites" ;; esac
  fi

  cmd_up
  local out rtt mode client workload
  out="$BENCH_DIR/results/$(date -u +%Y%m%d-%H%M%S)-$LABEL"
  mkdir -p "$out"
  echo "$CSV_HEADER" >"$out/results.csv"
  write_environment "$out"
  if [ -n "$SITES" ]; then
    WHERE=${WHERE:-a,b,c,d} RTTS=sites
    set_sites
    printf 'from to measured_ms\n%s' "$SITE_RTTS" >"$out/site-rtts.txt"
  fi
  WHERE=${WHERE:-a,b}
  for rtt in ${RTTS//,/ }; do
    [ -n "$SITES" ] || set_rtt "$rtt"
    for mode in ${MODES//,/ }; do
      set_mode "$mode"
      for client in ${WHERE//,/ }; do
        if [ -n "$SITES" ]; then
          rtt=$(site_rtt "$client" a)
          CLIENT_RTT=$(awk -v c="client-$client" '$1 == c && $2 == "pg-a" { print $3 }' <<<"$SITE_RTTS")
          CLIENT_RTT=${CLIENT_RTT:-0}
        fi
        for workload in ${WORKLOADS//,/ }; do
          # Beside the leader, the local copy is the leader: split would be mixed again.
          [ "$workload" = split ] && [ "$client" = a ] && continue
          run_case "$out" "$rtt" "$mode" "$client" "$workload"
        done
      done
    done
  done
  write_report "$out"
  echo
  echo "bench: done. Results: bench/results/$(basename "$out")/README.md"
}

COMMAND_LINE=$*
command=${1:-help}
[ $# -gt 0 ] && shift
case $command in
  doctor) cmd_doctor ;;
  up) cmd_up; compose ps ;;
  smoke) cmd_doctor; cmd_run --label smoke --rtt 30 --workload w1,tx1 "$@" ;;
  matrix)
    if [ "${1:-}" = --quick ]; then
      shift
      cmd_doctor; cmd_run --label matrix-quick --rtt 10,30,70,150 --workload tx1,tx20 "$@"
    else
      cmd_doctor; cmd_run --label matrix --rtt 10,30,70,150 --workload w1,tx1,tx5,tx20,mixed,split --seconds 30 "$@"
    fi
    ;;
  run) cmd_run "$@" ;;
  cancel) cmd_up; . "$BENCH_DIR/experiments/cancel-commit.sh" ;;
  down) need_env; compose --profile sites down -v --remove-orphans ;;
  ps) compose --profile sites ps ;;
  logs) compose logs "$@" ;;
  psql) compose exec "${1:-pg-a}" psql -U postgres ;;
  help | -h | --help) sed -n '2,/^set -euo/{/^set/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}" ;;
  *) die "unknown command $command (try: bench.sh help)" ;;
esac
