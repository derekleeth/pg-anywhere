#!/usr/bin/env bash
# Builds the package that people download: release/build.sh <version> <empty output directory>
# With IMAGE_FROM=<image>, it packs that image instead of building one.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../../.." && pwd)
VERSION=${1:?version}; OUT=$(mkdir -p "${2:?output directory}" && cd "$2" && pwd)
NAME=pg-anywhere-$VERSION-linux-amd64; W=$(mktemp -d); D=$W/$NAME
[ -z "$(ls -A "$OUT")" ] || { echo "$OUT isn't empty"; exit 1; }
mkdir -p "$D/licenses"
if [ -n "${IMAGE_FROM:-}" ]; then docker tag "$IMAGE_FROM" "localhost/pgha:$VERSION"
else docker build --platform linux/amd64 --provenance=false --pull --label org.opencontainers.image.version="$VERSION" \
  --label org.opencontainers.image.source=https://github.com/derekleeth/pg-anywhere -t "localhost/pgha:$VERSION" "$HERE/../node"; fi
docker save "localhost/pgha:$VERSION" | gzip -"${GZIP_LEVEL:-9}" >"$D/image.tar.gz"
for f in pgha install.sh README.md THIRD-PARTY.md; do sed "s/@VERSION@/$VERSION/g" "$HERE/$f" >"$D/$f"; done
chmod 755 "$D/pgha" "$D/install.sh"
cp "$HERE/../node/pgha.conf.example" "$D/"
# Links in the guide that lead to other files of the repository go to GitHub.
sed -E "s#\]\(\.\./#](https://github.com/derekleeth/pg-anywhere/blob/v$VERSION/#g; s#\]\(([a-z-]+\.md)#](https://github.com/derekleeth/pg-anywhere/blob/v$VERSION/docs/\1#g" \
  "$ROOT/docs/deployment-guide.md" >"$D/deployment-guide.md"
arg() { sed -n "s/^ARG $1=//p" "$HERE/../node/Dockerfile"; }
garage=$(sed -n 's/^FROM dxflrs\/garage:\(v[0-9.]*\).*/\1/p' "$HERE/../node/Dockerfile")
caddy=$(sed -n 's/^FROM caddy:\([0-9.]*\).*/\1/p' "$HERE/../node/Dockerfile")
get() { curl -fsSL --retry 5 --retry-all-errors "$1" -o "$2"; }
get "https://raw.githubusercontent.com/pgdogdev/pgdog/$(arg PGDOG)/LICENSE" "$D/licenses/pgdog.txt"
get "https://raw.githubusercontent.com/deuxfleurs-org/garage/$garage/LICENSE" "$D/licenses/garage.txt"
get "https://raw.githubusercontent.com/caddyserver/caddy/v$caddy/LICENSE" "$D/licenses/caddy.txt"
get "https://raw.githubusercontent.com/etcd-io/etcd/$(arg ETCD)/LICENSE" "$D/licenses/etcd.txt"
docker run --rm --entrypoint dpkg-query "localhost/pgha:$VERSION" -W -f '${Package} ${Version} ${source:Package} ${source:Version}\n' >"$D/licenses/debian-packages.txt"
(cd "$D" && find . -type f ! -name SHA256SUMS | sort | xargs sha256sum >SHA256SUMS)
tar -C "$W" --owner=0 --group=0 -czf "$OUT/$NAME.tar.gz" "$NAME"
(cd "$OUT" && sha256sum "$NAME.tar.gz" >"$NAME.tar.gz.sha256")
ls -l "$OUT"
