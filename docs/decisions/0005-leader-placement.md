# 0005: Each app's leader lives where the app writes

Status: **proposed**. To be decided in phase 2.

## Context

A single leader for everything makes every other site pay for distance on each statement. But the first apps this is meant for mostly write from one site each. They don't need to write from everywhere at the same time. They need to survive the loss of their site.

## Proposal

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

## To check first

- Which apps write from more than one site?
- Do apps share a database with each other?
