#!/usr/bin/env bash
# Runs one of the pg_replica prototype's tests against the Patroni bundle, for example:
#   test.sh failover isolate     test.sh steady 60     test.sh replace     test.sh wal
# The leader is replaced after TTL (20) seconds of silence, so faults last longer here: FAULT=40 WRITE=75.
export LIB="$(cd "$(dirname "$0")" && pwd)/lib.sh" FAULT="${FAULT-40}" WRITE="${WRITE-75}" HEAL="${HEAL-60}"
t=${1:?}; shift
exec bash "$(dirname "$0")/../pg-replica/$t.sh" "$@"
