# Roadmap

Phases match the [GitHub milestones](https://github.com/derekleeth/pg-anywhere/milestones). Each one ends with something that can be checked. Phase 2 decided on 2026-12-30 to [use the Patroni bundle](docs/decisions/0006-patroni-bundle.md) and to build no proxy for now, so phases 3 and 4 are on hold.

## Next: make the bundle ready for real use

1. **App test on the laptop:** done, see the [results](docs/app-test-results.md).
2. **Alerts:** done, to Slack and email ([how to turn them on](docs/deployment-guide.md#7-turn-on-alerts)). They still need a try with the real Slack and a real mail server.
3. **Real servers, with test data:** three sites with a database and three with backup storage. This covers what a laptop can't: a real power cut, real links, and upgrades.

## [Phase 0: Docs and baseline benchmarks](https://github.com/derekleeth/pg-anywhere/milestone/1)

No custom code. Done when the full baseline is committed and latency targets are agreed.

- [#1](https://github.com/derekleeth/pg-anywhere/issues/1) Run the smoke benchmark and commit the raw results
- [#2](https://github.com/derekleeth/pg-anywhere/issues/2) Run the full baseline matrix
- [#3](https://github.com/derekleeth/pg-anywhere/issues/3) Propose write latency targets
- [#4](https://github.com/derekleeth/pg-anywhere/issues/4) List which apps write from which site

## [Phase 1: Prototype with existing tools](https://github.com/derekleeth/pg-anywhere/milestone/2)

Try the two combinations from docs/prior-art.md under the same benchmark and failures. Done when both have results, including pass or fail on the [simplicity test](docs/simplicity-test.md).

- [#5](https://github.com/derekleeth/pg-anywhere/issues/5) Automate the SQLAlchemy and Alembic compatibility check
- [#6](https://github.com/derekleeth/pg-anywhere/issues/6) Prototype A: Patroni in strict quorum mode with PgDog
- [#7](https://github.com/derekleeth/pg-anywhere/issues/7) Prototype B: pg_replica with multi-host connection strings
- [#8](https://github.com/derekleeth/pg-anywhere/issues/8) Compare ways to read your own writes
- [#18](https://github.com/derekleeth/pg-anywhere/issues/18) Simplicity test: pass or fail for each prototype

## [Phase 2: Go/no-go on building our own](https://github.com/derekleeth/pg-anywhere/milestone/3)

**Decided: use the Patroni bundle, build no proxy** ([ADR 0006](docs/decisions/0006-patroni-bundle.md)). The choice was to use existing tools, extend one, or build. Nothing is chosen for real use until it passes the simplicity test.

- [#9](https://github.com/derekleeth/pg-anywhere/issues/9) Decide: use, extend or build
- [#10](https://github.com/derekleeth/pg-anywhere/issues/10) Choose the license

## [Phase 3: Minimal Rust proxy](https://github.com/derekleeth/pg-anywhere/milestone/4)

**On hold.** Write forwarding, with a fixed leader.

- [#11](https://github.com/derekleeth/pg-anywhere/issues/11) Forward the Postgres protocol to the leader
- [#12](https://github.com/derekleeth/pg-anywhere/issues/12) Report uncertain commits as unknown, never as success
- [#13](https://github.com/derekleeth/pg-anywhere/issues/13) Send BEGIN READ ONLY to the local standby

## [Phase 4: Failover and fault testing](https://github.com/derekleeth/pg-anywhere/milestone/5)

**On hold:** Patroni does this. Automatic failover that provably keeps acknowledged writes.

- [#14](https://github.com/derekleeth/pg-anywhere/issues/14) Elect and fence with Raft
- [#15](https://github.com/derekleeth/pg-anywhere/issues/15) Fault tests that check every acknowledged write

## [Phase 5: Transport and packaging](https://github.com/derekleeth/pg-anywhere/milestone/6)

iroh comparison on real servers, and one binary to install. The single binary may still come, after the bundle has run on real servers.

- [#16](https://github.com/derekleeth/pg-anywhere/issues/16) Compare iroh, WireGuard and direct TLS on real servers
- [#17](https://github.com/derekleeth/pg-anywhere/issues/17) Package as a single binary. It also has to run the backup storage. The Patroni bundle shows how to [replace a dead storage server](docs/garage-backups.md#replacing-a-dead-storage-server) without any Garage commands
