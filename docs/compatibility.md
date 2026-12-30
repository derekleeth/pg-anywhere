# Compatibility

Existing apps should need a new connection string and nothing else. The first target is FastAPI with SQLAlchemy and Alembic.

## What was checked

On 2026-12-28, against the benchmark's leader with `ANY 1` quorum commit, by logging every statement the server received. **There was no proxy in between**, so this shows what a proxy must handle, not that one does. Versions: PostgreSQL 16, SQLAlchemy 2.1.10, Alembic 1.20.1, psycopg 3.3.11, psycopg2 2.9.13, asyncpg 0.32.0. What works is now also an automated test, [`compat.py`](../prototypes/patroni/app/compat.py), which passed on 2026-12-30 against the Patroni bundle (PostgreSQL 18.6) and a plain PostgreSQL 19.0. How apps behave during a failover is in the [app test results](app-test-results.md).

### SQLAlchemy

| App does | psycopg | psycopg2 | asyncpg |
| :--- | :--- | :--- | :--- |
| One write | `BEGIN`, `INSERT`, `COMMIT` | same | same |
| One read | `BEGIN`, `SELECT`, `ROLLBACK` | same | same |
| Read with `postgresql_readonly=True` | `BEGIN READ ONLY`, … | same | same |
| `pool_pre_ping=True` adds | one empty statement | `SELECT 1` | `BEGIN`, `ROLLBACK` |

So a one-row write is three waits on the network, not one, and pre-ping adds one or two more. Every new connection also runs a handful of setup queries.

### Alembic

| Migration | Result |
| :--- | :--- |
| `create_table` in a transaction, with the `alembic_version` update | Worked, and arrived on the standby |
| `CREATE INDEX CONCURRENTLY` in an `autocommit_block()` | Worked, and arrived on the standby |

Physical replication copies DDL, sequences and `alembic_version` like any other change, so migrations run once, against the endpoint, and need no per-site step. Logical replication would not do that.

## Rules a proxy must follow for Alembic

- Everything goes to the leader. Alembic reads `alembic_version` to decide what to run, and a stale answer from a standby would run a migration twice. The read happens inside `BEGIN`, so the normal routing rule covers it.
- One client connection keeps one server connection for the whole migration when it uses session features, such as an advisory lock that stops two app instances from migrating at once. Take that lock [without waiting inside a statement](app-test-results.md#migrations), or `CREATE INDEX CONCURRENTLY` deadlocks.
- `CREATE INDEX CONCURRENTLY` must reach Postgres outside a transaction, exactly as sent.
- Never time out a long migration as if it were stuck.

**A migration can interrupt reads on standbys.** Replaying `ALTER TABLE` or `DROP` on a standby conflicts with queries running there. Postgres waits up to `max_standby_streaming_delay` (30 seconds by default), then cancels them. That is a known cost of [hot standby](https://www.postgresql.org/docs/19/hot-standby.html#HOT-STANDBY-CONFLICT).

## Reads from the local standby

Reads go to the leader unless the app says otherwise. With SQLAlchemy that is one extra engine that shares the pool:

```python
engine = create_engine("postgresql+psycopg://app@localhost/app")
readonly_engine = engine.execution_options(postgresql_readonly=True)
```

Sessions on `readonly_engine` send `BEGIN READ ONLY`, which Postgres enforces. PgDog [routes these to replicas already](https://docs.pgdog.dev/features/load-balancer/transactions/).

## Other Postgres features

Initial position for the first version. "Pinned" means the client keeps one server connection until it disconnects, like a direct connection.

| Feature | Plan | Risk |
| :--- | :--- | :--- |
| Prepared statements | Pinned connection. asyncpg and psycopg both use them | Lost on failover, like any reconnect |
| `SET`, temporary tables, session state | Pinned, leader | Temporary tables can't be created on a standby |
| Advisory locks | Leader, pinned | A failover releases them without telling the holder |
| `LISTEN` / `NOTIFY` | Leader, pinned. Standbys don't deliver notifications | Notifications are lost during failover |
| `COPY` | Leader, streamed | A large upload can't be resumed |
| Cancel requests | Forward, except while a commit waits for a standby | See [failure modes](failure-modes.md#client-disconnects-or-cancels-during-commit) |
| Two-phase commit | Not supported at first | |

Pinned connections are simple and behave like Postgres, but give no connection pooling. SQLAlchemy already pools in the app.
