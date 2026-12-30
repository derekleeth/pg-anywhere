#!/usr/bin/env bash
# Collects the source code that the licenses of the packed programs ask for: release/sources.sh <version> <output directory>
# PgDog and Garage (AGPL) with the libraries they were built with, and every Debian package in the image.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
VERSION=${1:?version}; OUT=$(mkdir -p "${2:?output directory}" && cd "$2" && pwd)
W=$(mktemp -d)
arg() { sed -n "s/^ARG $1=//p" "$HERE/../node/Dockerfile"; }
garage=$(sed -n 's/^FROM dxflrs\/garage:\(v[0-9.]*\).*/\1/p' "$HERE/../node/Dockerfile")
licenses() { # PgDog's fork of postgres-protocol links to license files that it doesn't contain, and cargo vendor stops at that
  local d f
  for d in "${CARGO_HOME:-$HOME/.cargo}"/git/checkouts/regress-*/*/deps; do
    for f in LICENSE-MIT LICENSE-APACHE; do
      [ ! -L "$d/postgres-protocol/$f" ] || [ -e "$d/$f" ] ||
        curl -fsSL --retry 5 --retry-all-errors "https://raw.githubusercontent.com/rust-postgres/rust-postgres/postgres-protocol-v0.6.12/$f" -o "$d/$f"
    done
  done
}
rust() { # name, repository, tag
  local dir=$W/$1-$3
  git clone -q --depth 1 --recurse-submodules -b "$3" "$2" "$dir"
  mkdir -p "$dir/.cargo"
  (cd "$dir" && cargo fetch --locked && if [ "$1" = pgdog ]; then licenses; fi && cargo vendor --locked >"$W/$1.toml" && cat "$W/$1.toml" >>.cargo/config.toml)
  tar -C "$W" --exclude=.git -c "$1-$3" | xz -T0 -6 >"$OUT/$1-$3-source.tar.xz"
}
rust pgdog https://github.com/pgdogdev/pgdog "$(arg PGDOG)" 2>"$W/pgdog.log" & a=$!
rust garage https://github.com/deuxfleurs-org/garage "$garage" 2>"$W/garage.log" & b=$!
mkdir "$W/debian"
docker run --rm --network host --entrypoint python3 -v "$HERE/debian_sources.py:/s.py:ro" -v "$W/debian:/out" "localhost/pgha:$VERSION" /s.py
wait $a || { tail "$W/pgdog.log"; exit 1; }
wait $b || { tail "$W/garage.log"; exit 1; }
tar -C "$W" -cf "$OUT/debian-packages-source.tar" debian
ls -l "$OUT"
