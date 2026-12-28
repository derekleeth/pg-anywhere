# 0003: A commit waits for one other site

Status: accepted, 2026-12-28. Latency still to be measured.

## Context

With asynchronous replication, a leader that dies loses commits it has acknowledged but not yet sent. Goal 1 forbids that.

## Decision

Three sites, with `synchronous_commit = on` and `synchronous_standby_names = 'ANY 1 (site_b, site_c)'` on the leader, adjusted when the leader changes. When no standby can confirm, writes wait or are refused. They never fall back to asynchronous.

## Consequences

- Each commit adds about one round trip to the **nearest** standby.
- Every acknowledged commit is on two of three sites, so one site can be lost.
- Promotion must compare both surviving nodes, or it can pick the one that misses a commit.
- One standby can be down for maintenance, but then losing the other stops writes.
- A session can weaken the guarantee with `SET synchronous_commit = off` or `local`. The endpoint should reject or report this.
- A canceled wait is reported as success with a warning ([failure modes](../failure-modes.md#client-disconnects-or-cancels-during-commit)).

## Alternatives

- **Asynchronous**: fast, and loses acknowledged writes. Kept in the benchmark as the baseline.
- **Wait for both standbys**: survives two lost sites, but the farthest site sets the speed, and any one outage stops writes.
