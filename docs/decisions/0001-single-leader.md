# 0001: One leader executes all writes

Status: accepted, 2026-12-28

## Context

Apps at several sites need to write. If several nodes accept writes at once, two of them can create the same key or change the same row, and something has to resolve it afterward.

## Decision

Any site accepts a connection, but one Postgres leader executes every write to a database at a given time.

## Consequences

- Constraints, sequences and locks behave as in ordinary Postgres. There are no conflicts to resolve.
- A write from another site pays the distance to the leader for **every statement**, not once per transaction. This is the largest cost of the design ([figures](../architecture.md#where-the-leader-should-be)).
- Writes pause while a new leader is elected.
- Write throughput is limited to one server.

## Alternatives

- **Active-active logical replication** (pgEdge and others): local write latency, but conflicts, and acknowledged writes can be lost when a site dies before sending them.
- **Distributed SQL databases**: solve this inside the storage layer, but they aren't stock Postgres.
