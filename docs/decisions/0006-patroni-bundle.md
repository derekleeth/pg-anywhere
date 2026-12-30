# 0006: Build on the Patroni bundle, without a proxy of our own

Status: accepted, 2026-12-30. This is the go/no-go decision of [phase 2](../../ROADMAP.md).

## Context

Three prototypes took the same failures, three simulated sites on one laptop:

| | Acknowledged writes lost | Writes back after a dead leader | [Simplicity test](../simplicity-test.md) | Passwords and encryption |
| :--- | :--- | :--- | :--- | :--- |
| [pg_replica](../pg-replica-results.md) | **Yes** | – | Failed | Not tested |
| [Patroni bundle](../patroni-results.md) | None | 20 to 28 s | Passed, also with [encryption and backups](../patroni-security-and-backups.md) | Yes |
| [pgBattery](../pgbattery-results.md) | None | 5 to 11 s | 3 of 4 checks | No passwords yet, alpha |

## Decision

- **Use the Patroni bundle as the base.** Each site runs one container with Postgres, Patroni, etcd, pgBackRest and the backup storage, managed by `pgha` with one config file.
- **Build no proxy for now.** Apps list all servers in their connection string, and the driver finds the leader. The [app test](../app-test-results.md) shows what that asks of an app.
- **A single binary may still come later** ([#17](https://github.com/derekleeth/pg-anywhere/issues/17)). It would replace the packaging, not the design.
- Each app's leader lives at the app's own site ([ADR 0005](0005-leader-placement.md)).

## Consequences

- Phases 3 and 4 of the roadmap, our own proxy and our own failover, are on hold.
- Writes stop for 20 to 30 s when a leader dies without warning. That is Patroni's shortest setting.
- Without a proxy, nothing protects an app from a silent server except the app's own timeouts, and nothing hides a failed transaction from it.
- `pgha` is about 1,200 lines that this project has to maintain, on top of four other projects' releases.

## Update, 2026-12-30: an existing pool as an option

Some apps run into the limit on connections. So the bundle now includes [PgDog](https://github.com/pgdogdev/pgdog), off by default, for [connection pooling](../connection-pool.md) and for reads from the standbys. Building a proxy of our own stays off the table, and an app doesn't need the pool.

## What would reopen this

- An app that has to write from several sites at once, or that can't be given the settings it needs. Then a proxy is worth another look, an existing one first.
- pgBattery with passwords and a stable release, since it fails over faster.
