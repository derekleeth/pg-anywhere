#!/usr/bin/env bash
# Tests the alerts with stand-ins for Slack and a mail server (inbox/). Nothing leaves this machine.
# First: ALERTS=on proto.sh reset, or up. ALERT_AFTER (60) is the seconds that a problem must last; set the same for both.
#   alerts.sh start             start the stand-ins; needed once after each proto.sh up or reset
#   alerts.sh <test>...         run these tests and record which messages arrived, in results/alerts
# Tests:
#   test       a test message from every site              switch    moving the leader on purpose
#   leader     the leader's server dies and comes back     cut       the leader's site is cut off from the other sites
#   two        two database sites die: no majority         last      all three die, only the storage site D is left
#   sender     pgha freezes at the site that sends         storage   two storage sites freeze, so backups fail
#   slack      Slack refuses all sites                     path      the sending site can reach neither Slack nor mail
#   flap       a problem that comes and goes               password  a wrong mail password at one site
set -uo pipefail
. "$(dirname "$0")/lib.sh"
W=${ALERT_AFTER:-60} BOX="$HERE/run/inbox" out="$HERE/results/alerts"
mkdir -p "$out" "$BOX"
turn_away() { echo "$2" >"$BOX/$1-down"; } # <slack|email> <sites, or nothing to accept all again>
start() {
  docker rm -f pg-anywhere-pat-inbox >/dev/null 2>&1
  : >"$BOX/messages.jsonl"; turn_away slack ""; turn_away email ""
  [ -f "$BOX/inbox.crt" ] || docker run --rm --entrypoint openssl -v "$BOX:/box" pg-anywhere-pat/node req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -subj /CN=inbox -addext "subjectAltName=IP:10.77.100.31" -keyout /box/inbox.key -out /box/inbox.crt 2>/dev/null
  docker run -d --init --name pg-anywhere-pat-inbox --network pg-anywhere-pat_wan --ip 10.77.100.31 -e ALERT_SMTP_PASSWORD="$APP_PASSWORD" \
    -v "$BOX:/box" -v "$HERE/inbox/inbox.py:/inbox.py:ro" --entrypoint python3 pg-anywhere-pat/node -u /inbox.py >/dev/null
  # The sites must trust the stand-ins as they would trust the real servers.
  for s in a b c d; do dc exec -T "pg-$s" sh -c 'cat >>/etc/ssl/certs/ca-certificates.crt' <"$BOX/inbox.crt"; done
}
began() { FROM=$(wc -l <"$BOX/messages.jsonl"); T0=$(date +%s); }
passed() { echo $(($(date +%s) - T0)); }
messages() { # what arrived since `began`, with the seconds that had passed. EMAIL_TEXT=1 shows the text of emails too
  tail -n +$((FROM + 1)) "$BOX/messages.jsonl" | docker run --rm -i --entrypoint python3 pg-anywhere-pat/node -c '
import json, sys
n = {"Slack": 0, "email": 0}
for line in sys.stdin:
    m = json.loads(line); n[m["to"]] += 1
    print("--- after %d s, %s from site %s%s" % (m["t"] - int(sys.argv[1]), m["to"], m["by"], ": " + m["subject"] if "subject" in m else ""))
    if m["to"] == "Slack" or sys.argv[2:]: print("\n".join("    " + l for l in m["text"].strip().splitlines() if l))
print("=== arrived: %d in Slack, %d emails" % (n["Slack"], n["email"]))' "$T0" ${EMAIL_TEXT:+x}
}
sender() { # the site that writes the messages now
  dc exec -T "pg-$(leader)" sh -c 'cd /var/lib/postgresql/tls; etcdctl --endpoints https://127.0.0.1:2379 --cacert ca.crt --cert site.crt --key site.key get --print-value-only /pgha/alerter/write' | tr -d '\r'
}
other() { local s; for s in c b a; do [[ " $* " = *" $s "* ]] || { echo $s; return; }; done; }
# Until all is good again and "solved" had time to arrive.
mended() {
  local i; wait_healthy 180 || echo "NOT WHOLE AGAIN"
  for i in $(seq 330); do status_at a | grep -q "all good" && break; sleep 1; done
  echo "all good after $(passed) s"; sleep $((2 * W + 30))
}
t_test() { local s; for s in a b c d; do echo "at $s:"; dc exec -T "pg-$s" pgha test-alert; done; }
t_switch() {
  local l to; l=$(leader); to=$(other "$l" c); echo "moving the leader from $l to $to"
  dc exec -T pg-a pgha switch "$to" >/dev/null 2>&1; sleep $((W + 40))
}
die() { # <site>...
  echo "killing: $*"; dc kill $(printf 'pg-%s ' "$@") >/dev/null 2>&1; sleep $((W + 75))
  echo "starting again after $(passed) s"; dc start $(printf 'pg-%s ' "$@") >/dev/null 2>&1; mended
}
t_leader() { local l; l=$(leader); echo "the leader is $l, the sender is $(sender)"; die "$l"; }
t_two() { die a b; }
t_last() { die a b c; }
t_cut() {
  local l; l=$(leader); echo "cutting off site $l, the leader; it still reaches Slack and mail"
  cut_site "$l"; sleep $((W + 75)); echo "healing after $(passed) s"; heal_site "$l"; mended
}
t_sender() {
  local s; s=$(sender); echo "freezing pgha at $s, the sender"; dc exec -T "pg-$s" pkill -STOP -f "[p]gha run"
  sleep $((W + 100)); dc exec -T "pg-$s" pkill -CONT -f "[p]gha run"; echo "thawed after $(passed) s"; mended
}
t_storage() {
  echo "freezing the storage at b and d"; freeze_store b d; sql "$(leader)" "SELECT pg_switch_wal()" >/dev/null
  sleep $((W + 100)); thaw_store b d; echo "thawed after $(passed) s"; mended
}
t_slack() {
  echo "Slack refuses every site, and site c dies"; turn_away slack abcd; dc kill pg-c >/dev/null 2>&1; sleep $((W + 75))
  turn_away slack ""; dc start pg-c >/dev/null 2>&1; echo "both back after $(passed) s"; sleep 200; mended
}
t_path() {
  local s v; s=$(sender); v=$(other "$s" "$(leader)"); echo "$s, the sender, reaches neither Slack nor mail, and site $v dies"
  turn_away slack "$s"; turn_away email "$s"; dc kill "pg-$v" >/dev/null 2>&1; sleep $((W + 75))
  turn_away slack ""; turn_away email ""; dc start "pg-$v" >/dev/null 2>&1; echo "both back after $(passed) s"; mended
}
t_flap() { # freezes for longer than a problem must last, and thaws for less than "solved" waits
  local i; echo "etcd at c freezes for $((W + 30)) s, 4 times, with $W s in between"
  for i in 1 2 3 4; do dc exec -T pg-c pkill -STOP -x etcd; sleep $((W + 30)); dc exec -T pg-c pkill -CONT -x etcd; sleep "$W"; done; mended
}
t_password() {
  echo "a wrong mail password at c"; cp "$HERE/run/site-c.conf" "$HERE/run/good"
  sed 's/^ALERT_SMTP_PASSWORD=.*/ALERT_SMTP_PASSWORD=wrong/' "$HERE/run/good" >"$HERE/run/site-c.conf"; dc restart pg-c >/dev/null 2>&1
  sleep $((W + 75)); cat "$HERE/run/good" >"$HERE/run/site-c.conf"; dc restart pg-c >/dev/null 2>&1; mended
}
[ $# -gt 0 ] || { sed -n '2,/^set/{/^set/d;s/^# \{0,1\}//;p;}' "$0"; exit; }
for t in "$@"; do
  if [ "$t" = start ]; then start; continue; fi
  { echo "## $t (a problem must last $W s)"; began; "t_$t"; messages; } 2>&1 | tee "$out/$t.txt"
done
