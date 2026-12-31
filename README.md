# pg-anywhere

Local PostgreSQL endpoints for apps in several data centers, without multi-master conflicts and without losing acknowledged writes. The name is a placeholder.

**Status: the [Patroni bundle](prototypes/patroni/README.md) is the base ([ADR 0006](docs/decisions/0006-patroni-bundle.md)), and has only run on a laptop.** A [connection pool](docs/connection-pool.md) is optional. No proxy of our own is planned for now. Next is a trial on real servers ([roadmap](ROADMAP.md)). Don't use this for real data.

## Problem

Apps in different data centers should each connect to a nearby endpoint that behaves like ordinary PostgreSQL. Active-active replication offers that, but it is complex to set up, and two sites writing at once can conflict, for example on primary keys.

## Goals, in order

1. No acknowledged write is lost when one data center dies.
2. Write latency is acceptable, shown by benchmarks.
3. Installing and running it is simple: ideally one binary next to stock Postgres.
4. Existing apps work without code changes where possible. The first target is FastAPI with SQLAlchemy, with Alembic migrations ([compatibility](docs/compatibility.md)).

## Non-goals

- Multi-master writes or conflict resolution.
- Sharding, or scaling writes beyond one server.
- A fork of Postgres, or a new storage engine.
- Surviving the loss of two of three sites without stopping writes.
- Replacing backups. Replication copies mistakes too.

## The design in short

Three sites each run stock Postgres. One is the leader and executes every write; the others follow through physical streaming replication. A commit is acknowledged only after a second site has it on disk. Details: [architecture](docs/architecture.md).

## Documents

| Document | About |
| :--- | :--- |
| [Deployment guide](docs/deployment-guide.md) | Draft: how the Patroni bundle works, and how to set it up, manage and restore it on real servers |
| [Package for download](prototypes/patroni/release/README.md) | Installs the bundle on servers without internet access. Built and tested by GitHub for each [release](https://github.com/derekleeth/pg-anywhere/releases) |
| [Architecture](docs/architecture.md) | Design, diagram, and the read, write and failover flows |
| [Decisions](docs/decisions/) | Why single leader, physical replication and quorum commit; what is still proposed |
| [Failure modes](docs/failure-modes.md) | Expected behavior for each kind of failure |
| [Compatibility](docs/compatibility.md) | SQLAlchemy, Alembic, and Postgres features a proxy could break |
| [Prior art](docs/prior-art.md) | PgDog, pg_replica, Patroni and others compared |
| [Simplicity test](docs/simplicity-test.md) | What counts as simple enough to install, run and troubleshoot |
| [pg_replica results](docs/pg-replica-results.md) | The first prototype: it lost acknowledged writes |
| [Patroni bundle results](docs/patroni-results.md) | The second prototype: it lost nothing and passed the simplicity test |
| [pgBattery results](docs/pgbattery-results.md) | The third prototype: it lost nothing and fails over faster, but has no passwords yet and failed one simplicity check |
| [Patroni bundle: encryption and backups](docs/patroni-security-and-backups.md) | The same bundle with both added: still nothing lost, and every restore exact |
| [When Patroni freezes](docs/patroni-guard.md) | How the bundle keeps an old leader from running on, and the tests |
| [Backups on a Garage cluster](docs/garage-backups.md) | The backups on our own servers: three sites keep a copy, built into the bundle, and survive losing storage sites |
| [App test results](docs/app-test-results.md) | What a FastAPI app with SQLAlchemy and Alembic notices when the leader fails, and the settings it needs |
| [Benchmark plan](docs/benchmark-plan.md) | What is measured, and how |
| [Baseline results](docs/baseline-results.md) | What quorum commit and distance cost, measured on one laptop |
| [Four-site results](docs/four-site-results.md) | The same with uneven distances between four sites |
| [Roadmap](ROADMAP.md) | Phases, milestones and issues |

## Run the benchmark

You need Docker with Compose v2, and bash (Git Bash on Windows).

```bash
bench/bench.sh doctor   # can Docker simulate the delay between sites?
bench/bench.sh smoke    # the smallest useful run
```

More in [bench/README.md](bench/README.md).

## License

Open source, license not chosen yet ([why it waits](docs/prior-art.md#licenses)). Until a license is added, default copyright applies.
