#!/usr/bin/env bash
# Does what the release workflow does, on this computer, from the last commit. Everything runs in one container with a Docker
# of its own, so it doesn't touch other containers and works from Git Bash on Windows too.
#   local.sh up                  start that container and copy the commit into it; run it again after a new commit
#   local.sh build <version>     build the package
#   local.sh test                install it on the simulated servers
#   local.sh sources <version>   collect the source code
#   local.sh out <directory>     copy the files for the release out of it
#   local.sh down                remove it, with everything in it
set -euo pipefail
export MSYS_NO_PATHCONV=1
N=pg-anywhere-release
in_it() { docker exec -e TMPDIR=/work/tmp -w /work/repo $N "$@"; }
R=prototypes/patroni/release
case ${1:-help} in
  up)
    if [ -z "$(docker ps -q -f name=^$N\$)" ]; then
      docker run -d --privileged --name $N -v $N-docker:/var/lib/docker -v $N-work:/work docker:dind >/dev/null
      docker exec $N apk add -q bash git curl xz tar gzip grep sed coreutils findutils cargo
      docker exec $N sh -c 'for i in $(seq 60); do docker info >/dev/null 2>&1 && exit; sleep 1; done; exit 1'
    fi
    docker exec $N sh -c 'rm -rf /work/repo; mkdir -p /work/repo /work/tmp'
    git -C "$(git rev-parse --show-toplevel)" archive HEAD | docker exec -i $N tar x -C /work/repo ;;
  build) docker exec $N sh -c 'rm -rf /work/package'; in_it bash $R/build.sh "$2" /work/package ;;
  test) # on servers that are left from an earlier try, start again
    docker exec $N sh -c 'docker rm -fv vm-a vm-b vm-c vm-d; docker network rm vms; rm -rf /work/newer' >/dev/null 2>&1 || true
    in_it bash -c "IMAGE_FROM=\$(docker images -q localhost/pgha | head -n 1) GZIP_LEVEL=1 bash $R/build.sh 9.9.9 /work/newer && bash $R/test-vms.sh /work/package/*.tar.gz /work/newer/*.tar.gz" ;;
  sources) docker exec $N sh -c 'rm -rf /work/sources'; in_it bash $R/sources.sh "$2" /work/sources ;;
  out) mkdir -p "$2"; docker exec $N tar c -C /work package sources | tar x -C "$2" --strip-components 1 ;;
  down) docker rm -fv $N; docker volume rm $N-docker $N-work ;;
  *) sed -n '2,/^set/{/^set/d;s/^# \{0,1\}//;p;}' "$0" ;;
esac
