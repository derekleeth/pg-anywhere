# 0005: Each app's leader lives where the app writes

Status: accepted, 2026-12-30, together with [ADR 0006](0006-patroni-bundle.md).

## Context

A single leader for everything makes every other site pay for distance on each statement. But the first apps this is meant for mostly write from one site each. They don't need to write from everywhere at the same time. They need to survive the loss of their site.

## Decision

Run one Postgres cluster per home site instead of one for all apps. Each cluster has its leader at the site where its apps write, and standbys at the other two.

```text
           Site A      Site B      Site C
cluster 1  leader      standby     standby     apps that live in A
cluster 2  standby     leader      standby     apps that live in B
```

## Consequences

- In normal operation a write costs one round trip for the commit, whatever the number of statements. The remote penalty appears only after a failover.
- Existing tools cover most of this. libpq-based drivers can list several hosts and pick the writable one (`target_session_attrs=read-write`), so a custom proxy may not be needed. That makes "don't build it" a real outcome for phase 2.
- Several Postgres instances per server: more memory and more to monitor. Tooling has to hide that, or goal 3 suffers.
- Apps can't join tables or share transactions across clusters.
- An app that really writes from several sites still needs forwarding.

## Known about the first apps

- They normally run at two sites, and at three when they need three instances. The leader goes to the site where the app mainly runs.
- An instance at the other site can write too, but pays the distance to the leader for every statement.
- Still to check: do apps share a database with each other?
