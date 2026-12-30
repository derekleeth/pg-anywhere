# App test results

**A FastAPI app with SQLAlchemy and Alembic works on the [Patroni bundle](patroni-results.md) with a new connection string. To come back quickly after a leader failure it also needs a few settings, and retried requests need care.** With those in place, 10 leader failures lost no order that the app had confirmed. A version with one common mistake did lose some, see [below](#retries-can-confirm-something-that-gets-lost).

Measured on 2026-12-30 on one laptop with three simulated sites: PostgreSQL 18.6, SQLAlchemy 2.1.10, Alembic 1.20.1, psycopg 3.3.11, asyncpg 0.32.0. Round trips were 14 ms (A–B), 30.5 ms (A–C) and 31.9 ms (B–C). Setup and scripts: [prototypes/patroni](../prototypes/patroni/README.md).

## What was tested

A small shop runs at sites A and B, with the leader at A. Eight simulated users per app place an order, look at it, and place the next one. An order that fails or takes longer than 10 s is tried again until it works. The app ran five times side by side:

- **Plain:** only the connection string changed, everything else is SQLAlchemy's default. With psycopg and asyncpg.
- **Tuned:** with the [settings below](#settings-an-app-needs). With psycopg (sync and async) and asyncpg.

## What users notice

The longest time in which no order succeeded, over all runs:

| What happened to the leader | Plain | Tuned |
| :--- | ---: | ---: |
| Planned move (`pgha switch`) | 2.2 to 2.3 s | 2.1 to 2.3 s |
| Server killed | 32 to 51 s | **19 to 28 s** |
| Whole site cut off, users of the other site | 37 to 51 s | **19 to 24 s** |
| Server frozen | 36 to 42 s | **19 to 25 s** |
| Only Patroni frozen | 11 to 18 s | 11 to 19 s |

- A cut-off site can't place orders until it is connected again, about 38 s here. That is on purpose.
- During a planned move each user saw about two errors, for 2 s. Errors mostly say that no server in the list accepts writes. An app that tries again after half a second hides most of this.
- Plain apps often hung until the old server came back. With a server that stayed dead for almost 3 minutes, they needed 33 s at A and 51 s at B, against 22 s when tuned.
- Without a fault, the median order took about 30 ms at the leader's site and 100 to 145 ms at the other, which pays the distance for every statement. The tuned apps are slower there, because the pre-ping adds one or two round trips.

## Settings an app needs

All of them are in [`db.py`](../prototypes/patroni/app/db.py).

| Setting | Why |
| :--- | :--- |
| All three servers in the connection string, the local one first, and `target_session_attrs=read-write` | The driver finds the leader |
| `pool_pre_ping=True` | Replaces connections that died with the old leader |
| psycopg: `connect_timeout=2`, `tcp_user_timeout=5000`, keepalives | Gives up on a dead or cut-off server |
| asyncpg: connect to each server in turn with its own `timeout=2`, about 10 lines | asyncpg's own timeout covers the whole list, so a dead first server uses it up |
| Async apps: `asyncio.timeout(10)` around each request's database work, and `command_timeout=10` for asyncpg | Notices a server that accepts connections but doesn't answer |
| Pool size × app processes well below 100 | 100 connections is the limit of each server. When commits hang, every pool fills up; in the test, ten app processes reached the limit |

Sync psycopg has no timeout for a server that hangs while its network still answers. In the test, `pool_pre_ping`, short pool waits and new connections were enough.

## Retries can confirm something that gets lost

**This is the most important result for an app's code.** When a request fails during a failover, the app can't know whether it was saved.

- **Without an idempotency key, a retry can save it twice.** In long outages this happened to nearly all users of the plain apps, and now and then with the tuned ones.
- **With a key** (a unique ID for each click, stored with the order), nothing was saved twice in any run.
- **But looking up the key isn't enough.** The first version of the app answered a retry with "already saved" when it found the key. That confirmed orders that were lost afterwards: 8, 14 and 11 in three runs with only Patroni frozen, and 8 in one of two runs with a cut-off site and a timeout of 5 s.

What happened there: the commit waited for a second site, which couldn't answer. The app's timeout canceled the wait, and Postgres then [keeps the order on the leader alone](failure-modes.md#client-disconnects-or-cancels-during-commit). The retry found it there. Then another site became leader, without that order.

**The fix is to write before confirming.** If the key exists, touch that row and commit. The commit has to wait for a second site like any other:

```python
except IntegrityError:  # this click has been saved before
    s.rollback()
    order_id = s.scalars(update(Order).where(Order.idempotency_key == key)
                         .values(idempotency_key=key).returning(Order.id)).one()
    s.commit()
    return order_id
```

| | Only reads the key | Writes before confirming |
| :--- | :--- | :--- |
| Leader failures | 8 | 10 |
| Confirmed orders lost | **41, in 4 of them** | **0** |
| Orders confirmed while both standbys were frozen, so that no second site had them | 16 in the run where this was counted | 0 |

Only the async apps were hit, since only they cancel. The same applies to any code that reads the database to find out whether an earlier write was saved.

**Reads can be old for a moment.** In two runs with a frozen server, a look at a fresh order found nothing, 5 times in all, although the order was there. The one that was traced happened just as the old leader woke up.

## Migrations

`alembic upgrade head` runs once, against the same connection string, and reaches all sites.

| Case | Result |
| :--- | :--- |
| Two app instances migrate at the same moment, no lock | One of them failed in 5 of 5 tries |
| The same with `pg_advisory_lock`, the usual advice | **Deadlock** in 5 of 5 tries, when a migration has `CREATE INDEX CONCURRENTLY`: that waits for every open transaction, also the one that waits for the lock |
| The same with `pg_try_advisory_lock`, tried again every 0.5 s | Worked in 5 of 5 tries |
| Leader killed in the middle of a migration in a transaction | Nothing of it was left. Running it again worked |
| Leader killed in the middle of `CREATE INDEX CONCURRENTLY` | An invalid index was left, and running it again failed with "already exists". Worked with `DROP INDEX CONCURRENTLY IF EXISTS` before it in the same migration |

So: take the lock as in [`env.py`](../prototypes/patroni/app/migrations/env.py), or run migrations from one place only, and start each concurrent index with a `DROP`. `IF NOT EXISTS` would be wrong there, since it accepts the invalid index.

The [compatibility check](../prototypes/patroni/app/compat.py) passed all 16 checks against the bundle and against a plain PostgreSQL 19.0: psycopg, psycopg2 and asyncpg, and Alembic up, down and with a lock.

## What this says about the bundle

- **No proxy is needed for an app like this**, but the app has to be able to change its settings.
- The largest risk is a frozen Patroni whose Postgres keeps running. A watchdog that stops such a Postgres would shorten the time in which an app can be misled. The bundle had none in these tests, and [has one since](patroni-guard.md).

## Limits

- One laptop, few runs of each kind, one small app, light load. No real app has been tried.
- A frozen container still acknowledges network packets. A server that is really frozen wouldn't, so psycopg would notice it sooner.
- One run with a frozen server (`152612`) was about ten times slower than the others for an unknown reason. It was repeated, and both count above.
- In the earlier tests, "site cut off" cut only the database server. The apps there could still reach the other sites. Here the app is cut off too.
