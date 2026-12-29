#!/usr/bin/env bash
# Runs one of the pg_replica prototype's tests against pgBattery, for example:
#   test.sh failover isolate     test.sh steady 60     test.sh replace     test.sh wal
# The faults last as long as for pg_replica, and with FAULT=40 WRITE=75 as long as for Patroni.
export LIB="$(cd "$(dirname "$0")" && pwd)/lib.sh" FAULT="${FAULT-13}" WRITE="${WRITE-45}" HEAL="${HEAL-60}"
t=${1:?}; shift
exec bash "$(dirname "$0")/../pg-replica/$t.sh" "$@"
