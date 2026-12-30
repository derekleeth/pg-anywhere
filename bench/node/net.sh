#!/usr/bin/env bash
# Simulated distance between sites. Both ends of a link run this, so each adds half the round trip.
#
#   net.sh delay <round-trip ms>   0 removes the delay
#   net.sh sites <round-trip ms> <site number> ...   a different delay to each other site
#   net.sh rtt <host>              measured round trip, in ms (average of 5 pings)
set -euo pipefail

case ${1:?} in
  delay)
    wan=$(ip -o -4 addr show | awk 'index($4, "10.77.100.") == 1 { print $2 }')
    [ -n "$wan" ] || { echo "net: no wan interface" >&2; exit 1; }
    tc qdisc del dev "$wan" root 2>/dev/null || true
    [ "$2" = 0 ] && exit 0
    half=$(awk -v rtt="$2" 'BEGIN { print rtt / 2 }')
    # A large queue, so that netem delays packets under load instead of dropping them.
    tc qdisc add dev "$wan" root netem delay "${half}ms" limit 100000
    ;;
  sites)
    shift
    wan=$(ip -o -4 addr show | awk 'index($4, "10.77.100.") == 1 { print $2 }')
    [ -n "$wan" ] || { echo "net: no wan interface" >&2; exit 1; }
    tc qdisc del dev "$wan" root 2>/dev/null || true
    # Band 1 takes everything that no filter matches, without a delay. Each other site gets a band with its own delay.
    tc qdisc add dev "$wan" root handle 1: prio bands $(($# / 2 + 1)) priomap 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
    band=1
    while [ $# -gt 0 ]; do
      band=$((band + 1))
      half=$(awk -v rtt="$1" 'BEGIN { print rtt / 2 }')
      tc qdisc add dev "$wan" parent "1:$band" netem delay "${half}ms" limit 100000
      # The site's Postgres node, its client and its backup storage.
      for host in "10.77.100.1$2" "10.77.100.2$2" "10.77.100.3$2"; do
        tc filter add dev "$wan" parent 1: protocol ip prio 1 u32 match ip dst "$host/32" flowid "1:$band"
      done
      shift 2
    done
    ;;
  rtt)
    # One unmeasured ping first: with an empty neighbour cache, the first packet also waits a round trip for ARP.
    ping -n -q -c 1 "$2" >/dev/null
    out=$(LC_ALL=C ping -n -q -c 5 -i 0.2 "$2")
    awk -F/ '/^rtt/ { print $5 }' <<<"$out"
    ;;
  *) echo "net: delay, sites or rtt" >&2; exit 1 ;;
esac
