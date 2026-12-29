# Prior art

Checked on 2026-12-28 from each project's own documentation. Claims are the projects' own, except for [pg_replica](pg-replica-results.md), [Patroni](patroni-results.md) and [pgBattery](pgbattery-results.md), which we have tested.

| | PgDog | pg_replica | Patroni |
| :--- | :--- | :--- | :--- |
| What it is | Proxy: pooling, read/write split, sharding | Postgres extension: Raft failover | Failover manager around Postgres |
| Written in | Rust | Rust | Python |
| License | AGPL-3.0, plus a paid edition | AGPL-3.0 since at least 0.7.2; 0.6.0 was GPL-3.0 | MIT |
| Speaks the Postgres protocol to apps | Yes | No, apps connect to Postgres | No, needs a proxy or multi-host clients |
| Elects a leader | No, follows whoever is primary | Yes, Raft inside Postgres | Yes, through etcd, Consul, ZooKeeper or Kubernetes |
| Fences the old leader | No | Yes: read-only without a majority, plus a watchdog | Yes: leader lease, optional watchdog |
| Quorum commit | Not its job | Optional, `ANY 1` with three nodes | Yes, `synchronous_mode: quorum` with strict mode |
| Extra services | None | None | A consensus store at three sites |
| PostgreSQL 19 | Not checked | No, only 18 (0.7.7) | Yes |
| Maturity | In active development, used in production | Young, 0.x, few maintainers | Long established, 5.0 in December 2026 |

## PgDog

- Sends transactions to the primary by default and [`BEGIN READ ONLY` transactions to a replica](https://docs.pgdog.dev/features/load-balancer/transactions/). That is the [read rule](architecture.md#read-flow) we want, and it already works with SQLAlchemy's read-only option.
- Handles prepared statements, LISTEN/NOTIFY and advisory locks in [transaction pooling](https://docs.pgdog.dev/features/connection-pooler/).
- [Follows a failover but doesn't perform one](https://docs.pgdog.dev/features/load-balancer/replication-failover/). Its documentation warns that with two primaries alive, writes can go to either, so something else must fence.
- To find out: does it pass on the canceled-commit warning? Does it prefer the local replica?

## pg_replica

- **Tested on 2026-12-28: it [lost acknowledged writes](pg-replica-results.md)** when the leader was cut off or frozen.
- Closest to "one thing next to stock Postgres": an extension with [Raft, fencing and rejoin](https://pgxn.org/dist/pg_replica/0.7.2/README.html), and no separate store.
- [Zero loss is optional](https://pgxn.org/dist/pg_replica/0.7.2/docs/DURABILITY.html), through `pg_replica.synchronous = on`.
- Its documented timings (250 ms heartbeats, 1 to 2 second elections) suggest one data center. In our test it didn't form a cluster at 70 ms or more, and the timings can't be changed.
- Its durability guide doesn't mention canceled commits. A small project carries a risk of being abandoned.

## Patroni

- The safest starting point for goal 1: with [synchronous mode](https://patroni.github.io/latest/replication_modes.html) it promotes only a node known to have every acknowledged commit.
- `synchronous_mode_strict` is required here. Without it, Patroni turns synchronous replication off when no standby is left, to keep writes going.
- Documents the canceled-commit gap openly.
- [Multi-site guidance](https://patroni.github.io/latest/ha_multi_dc.html): the store needs three sites, and etcd's timeouts must be raised above 100 ms round trips.
- Costs simplicity: Patroni, etcd and a proxy at each site, against the goal of one binary. As separate parts they would fail the [simplicity test](simplicity-test.md), so this route needs a bundle. [Ours](patroni-results.md) lost nothing in 26 leader failures and passed.

## Others

| Tool | Why it isn't a main candidate |
| :--- | :--- |
| pgEdge and other active-active replication | Conflicts, the problem this project starts from |
| [Datadog PG Proxy](https://www.datadoghq.com/blog/open-source-pg-proxy.md) | New (December 2026) proxy in Go with read routing. Same role as PgDog; worth a look in phase 1 |
| [pgBattery](https://github.com/electricapp/pgbattery) | One Rust program per site with failover and routing. [Tested](pgbattery-results.md): lost nothing and was faster than Patroni, but it is an alpha without passwords. The one to watch |
| Multi-host connection strings | Not a tool but built into libpq drivers. Finds the leader without any proxy. The simplest option to beat |

## Build, extend or combine

**Current lean: combine first.** The parts exist: Patroni or pg_replica for safe failover, and PgDog or multi-host connection strings for routing. What seems to be missing is one simple package, and correct handling of canceled commits. Phase 1 tests two combinations:

1. Patroni in strict quorum mode, etcd at three sites, and PgDog at each site. Expected to be safe, but more to run.
2. pg_replica with multi-host connection strings and no proxy. Tested first; it [failed](pg-replica-results.md).

Both also take the [simplicity test](simplicity-test.md), which is pass or fail: steps to install, services to run, steps to replace a dead site, and whether one command can say what is broken.

## Licenses

This project is open source, so AGPL tools can be used and extended. The choice matters in one case: code derived from PgDog or pg_replica would have to be AGPL as well. Running them unmodified next to our code doesn't require that. The license is therefore chosen with the phase 2 decision. This is a summary, not legal advice.
