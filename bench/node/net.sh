#!/usr/bin/env bash
# Simulated distance between sites. Both ends of a link run this, so each adds half the round trip.
#
#   net.sh delay <round-trip ms>   0 removes the delay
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
  rtt)
    # One unmeasured ping first: with an empty neighbour cache, the first packet also waits a round trip for ARP.
    ping -n -q -c 1 "$2" >/dev/null
    out=$(LC_ALL=C ping -n -q -c 5 -i 0.2 "$2")
    awk -F/ '/^rtt/ { print $5 }' <<<"$out"
    ;;
  *) echo "net: delay or rtt" >&2; exit 1 ;;
esac
