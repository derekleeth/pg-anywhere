# 0002: Physical streaming replication moves the data

Status: accepted, 2026-12-28

## Context

Every site needs an identical copy. The candidates are replaying SQL, logical replication, and shipping the write-ahead log (WAL).

## Decision

Use Postgres's own physical streaming replication. Never replay SQL statements at each site: `now()`, `random()`, sequences and concurrent execution would make the copies drift.

## Consequences

- Standbys are exact copies, including DDL, sequences, roles and `alembic_version`. Migrations run once.
- A standby can be promoted without knowing anything about the schema.
- The whole Postgres instance is copied, not single databases. All sites need the same major version and architecture.
- Major upgrades need a separate plan, since versions can't be mixed.
- All sites should use the same operating system image. A different glibc sorts text differently and can silently break indexes after a failover.
- Standbys are strictly read-only, and replaying DDL can cancel queries there.
