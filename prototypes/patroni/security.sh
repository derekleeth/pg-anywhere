#!/usr/bin/env bash
# Tries to get in without the cluster's key, from a machine on the same network, and looks for readable traffic.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
mkdir -p "$HERE/results/security"
wait_healthy 60 || { echo "the cluster isn't whole"; exit 1; }
l=$(leader); ip=10.77.100.1$(num "$l")
tmp=$(mktemp -d); n=100
refused() { n=$((n + 1)); check "$@" >"$tmp/$n" & } # the checks run at the same time
check() { # <what> <what the answer must contain> <command>...: must fail, and for the right reason
  local what=$1 why=$2 out; shift 2
  if out=$("$@" 2>&1 </dev/null); then echo "NOT REFUSED: $what"
  elif grep -qiE "$why" <<<"$out"; then echo "refused: $what"
  else echo "UNCLEAR: $what: $(tail -n 1 <<<"$out")"; fi
}
in_client() { dc exec -T client-a timeout 15 python -c "$1"; }
get="import ssl, urllib.request as u; c = ssl.create_default_context(cafile='/public/ca.crt')"
psql_as() { dc exec -T -e PGCONNECT_TIMEOUT=5 client-a timeout 15 psql -X "$1" -c 'SELECT 1'; }
{
  refused "etcd without encryption" "disconnected|reset|bad status|400|timed out" in_client "import urllib.request as u; u.urlopen('http://$ip:2379/version', timeout=5)"
  refused "etcd without a certificate" "certificate|broken pipe|reset" in_client "$get; u.urlopen('https://$ip:2379/version', timeout=5, context=c)"
  refused "etcd between sites (port 2380) without a certificate" "certificate|broken pipe|reset" in_client "$get; u.urlopen('https://$ip:2380/version', timeout=5, context=c)"
  refused "Patroni API without encryption" "disconnected|reset|closed|400|timed out" in_client "import urllib.request as u; u.urlopen('http://$ip:8008/patroni', timeout=5)"
  refused "Patroni API without a certificate" "certificate|broken pipe|reset" in_client "$get; u.urlopen('https://$ip:8008/patroni', timeout=5, context=c)"
  # A certificate from an authority with the same name, but made with another key.
  sed "s/^CLUSTER_KEY=.*/CLUSTER_KEY=$(printf 'f%.0s' {1..64})/" "$HERE/run/site-a.conf" >"$HERE/run/other.conf"
  other() { docker run --rm --network pg-anywhere-pat_wan --entrypoint timeout -v "$HERE/run/other.conf:/etc/pgha.conf:ro" pg-anywhere-pat/node 15 python3 -c "
import sys; sys.argv = ['pgha', 'key-only']
src = open('/usr/local/bin/pgha').read().split('# ---- run ----')[0]
exec(src); write_tls(); c = ssl._create_unverified_context(); c.load_cert_chain(TLS + '/site.crt', TLS + '/site.key')
$1"; }
  refused "etcd with a certificate from another key" "alert|certificate|broken pipe|reset" other "urllib.request.urlopen('https://$ip:2379/version', timeout=5, context=c)"
  refused "Patroni API with a certificate from another key" "alert|certificate|broken pipe|reset" other "urllib.request.urlopen('https://$ip:8008/patroni', timeout=5, context=c)"
  refused "replication with a certificate from another key" "alert|certificate|unknown ca" other "sys.exit(subprocess.run(['psql', f'host=$ip user=replicator dbname=postgres replication=1 sslmode=require sslcert={TLS}/site.crt sslkey={TLS}/site.key', '-c', 'IDENTIFY_SYSTEM']).returncode)"
  refused "a site with another key accepting our servers" "verify failed" other "http('https://$ip:2379/version')"
  refused "an app without encryption" "no encryption" psql_as "host=$ip user=app password=$APP_PASSWORD dbname=postgres sslmode=disable"
  refused "an app with a wrong password" "password authentication failed" psql_as "host=$ip user=app password=wrong dbname=postgres"
  refused "the superuser from another machine, with a password" "rejects|valid client certificate" psql_as "host=$ip user=postgres password=x dbname=postgres"
  refused "replication from another machine, with a password" "rejects|valid client certificate" psql_as "host=$ip user=replicator password=x dbname=postgres replication=1"
  if grep -q ^POOL=on "$HERE/run/site-a.conf"; then
    refused "the pool without encryption" "only TLS" psql_as "host=$ip port=6432 user=app password=$APP_PASSWORD dbname=postgres sslmode=disable"
    refused "the pool with a wrong password" "password for user" psql_as "host=$ip port=6432 user=app password=wrong dbname=postgres"
    refused "the superuser through the pool" "password for user" psql_as "host=$ip port=6432 user=postgres password=x dbname=postgres"
    refused "the pool's admin console with a wrong password" "password for user" psql_as "host=$ip port=6432 user=pgha password=x dbname=admin"
    refused "an app's name from a site, with a certificate from another key" "alert|certificate|unknown ca" other "sys.exit(subprocess.run(['psql', f'host=$ip user=app dbname=postgres sslmode=require sslcert={TLS}/site.crt sslkey={TLS}/site.key', '-c', 'SELECT 1']).returncode)"
  fi
  refused "the backup storage without its key" "403" in_client "$get; u.urlopen('https://storage.pgha:3900/backups/?list-type=2', timeout=5, context=c)"
  refused "the backup storage without encryption" "400" in_client "import urllib.request as u; u.urlopen('http://10.77.100.14:3900/backups/', timeout=5)"
  refused "Garage's own port with a wrong secret" "error|handshake|closed" dc exec -T pg-c env RUST_LOG=off GARAGE_RPC_HOST="$(garage d node id -q)" GARAGE_RPC_SECRET="$(printf 'f%.0s' {1..64})" timeout 15 garage -c /none status
  wait; cat "$tmp"/*; rm "$HERE/run/other.conf"
  psql_as "host=$ip user=app password=$APP_PASSWORD dbname=postgres" >/dev/null 2>&1 && echo "accepted: an app with its password, checking the server's certificate" || echo "THE APP CAN'T LOG IN"
  echo "replication connections at the leader:"
  sql "$l" "SELECT '  ' || application_name || ': ' || version || ', ' || cipher || ', client certificate ' || client_dn FROM pg_stat_ssl JOIN pg_stat_replication USING (pid) ORDER BY 1"
} 2>&1 | tr -d '\r' | tee "$HERE/results/security/result.txt"
rm -r "$tmp"
grep -qE "NOT REFUSED|UNCLEAR|CAN'T" "$HERE/results/security/result.txt" && { echo FAIL; exit 1; }
echo PASS
