# Connection pool results

**The [Patroni bundle](patroni-results.md) can run [PgDog](https://github.com/pgdogdev/pgdog), so that many app connections share a few database connections.** It lost no confirmed write in 10 failure runs. It is off by default, and one line in the config file turns it on. How to use it: [deployment guide](deployment-guide.md#use-the-connection-pool).

Tested on 2026-12-30 with PgDog 0.1.69, PostgreSQL 18, SQLAlchemy 2.1.10, Alembic 1.20.1, psycopg 3.3.11, psycopg2 2.9.13 and asyncpg 0.32.0. These results come from simulated servers without distances between the sites, and from a stand-in image with the same program versions on another Linux. The run with the real image and simulated distances isn't in here yet.

## What it does for an app

| 500 app connections at once, `max_connections` = 100 | Directly | Through the pool |
| :--- | ---: | ---: |
| Got a connection | 73 | **500** |
| Most database connections in use | 89 | 17 |

The apps wrote one short transaction per second each. The pool helps with many connections that are mostly idle. It can't help when all of them work at the same time: then they wait, and after 5 seconds they get an error.

**Reads from the standbys:** read-only transactions go to a standby, and the one at the same site comes first. With SQLAlchemy that is [one extra engine](deployment-guide.md#use-the-connection-pool). Everything else goes to the leader.

## Two leaders at once

PgDog's own documentation warns that [it can't protect against two leaders](https://docs.pgdog.dev/features/load-balancer/replication-failover/). In the bundle it doesn't have to: a commit is confirmed only when a second site has it, and an old leader without a second site can't confirm any. PgDog only has to pass on what Postgres says, and to find the new leader. When two servers claim to lead, it takes the one that was promoted last.

Five drivers wrote through the pool, from apps at A (the leader) and B. Every confirmed write was looked up afterwards.

| What failed | Runs | Lost | Longest time without writes |
| :--- | ---: | ---: | :--- |
| The leader's server is killed | 2 | 0 | 15 to 21 s; asyncpg at A 45 s in one run |
| The leader is cut off from the other sites | 1 | 0 | 21 s at B, 48 s at A, which was cut off |
| The leader is cut off, and B and C are uneven | 1 | 0 | 21 s at B, 52 s at A |
| The leader's server freezes | 1 | 0 | 20 to 22 s with asyncpg at B, 48 s with the others |
| Postgres at the leader hangs | 2 | 0 | 10 to 17 s |
| The link between A and B is cut | 1 | 0 | 34 s at B, none at A |
| The link between B and C is cut | 1 | 0 | Under 1 s |
| The leader is cut off, apps with `target_session_attrs=read-write` | 1 | 0 | 54 s |


- **An app must not ask the pool for `target_session_attrs=read-write`.** After a failover the pool can go on calling itself read-only, because it remembers what a server said when it was still a standby. Apps with that setting stayed without a leader for 54 seconds instead of 21.
- An app at a cut-off site can't write until the site is back, as without the pool.
- With a server that freezes but whose network still answers, some apps hang until it is back, as without the pool.

## Canceled commits

A commit that is canceled while it waits for a second site [stays on the leader alone](app-test-results.md#retries-can-confirm-something-that-gets-lost). With shared connections there is one more danger: the cancel of one app could hit the commit of another, which would then be told that its write is safe.

That didn't happen. While both standbys were frozen, 12 apps canceled 3,695 statements in 20 seconds beside 5 apps that waited for their commits. None of those commits was confirmed. An app that disconnects during its commit doesn't cancel it either: the row stayed invisible until a standby had it, both directly and through the pool.

**The advice for retries stays the same:** write before you confirm. An app that looks up an earlier write must not do that on a standby.

## What works through it

| Checked | Result |
| :--- | :--- |
| SQLAlchemy with psycopg, psycopg2 and asyncpg, prepared statements included | Works |
| A write on the read-only engine | Refused (checked with psycopg and psycopg2) |
| Alembic, with `CREATE INDEX CONCURRENTLY` and with a `pg_try_advisory_lock` | Works. Two instances migrated at once without errors in 5 of 5 tries |
| `SET`, transactions left open by an app that died, session advisory locks | One app doesn't disturb another |
| A new app, a changed password | Work after about 5 seconds, with nothing to configure |
| A wrong, old or expired password, a removed app, another app's database, the superuser | Refused |
| `LISTEN` and `NOTIFY` | Not through the pool. Use port 5432 |

## How it fits into the bundle

- `pgha` starts and watches PgDog like the other parts, and writes its configuration.
- **There is no second list of users.** `pgha` reads the password hashes from Postgres, and PgDog checks passwords against those. To Postgres it logs in with the site's certificate, so no password is stored.
- It never opens more connections than Postgres accepts. The room is divided evenly between sites and app logins, and 25 connections stay free for everything else.
- Only the open source edition is used, unmodified. It is under the AGPL. The paid edition adds monitoring and management, which `pgha status` covers here as far as it is needed.
- Turning it on in a running cluster means restarting one site after the other. Writes paused for 2.5 seconds, when the leader moved.

## Simplicity test

It still passes all four checks, counted with the pool turned on.

| Check | Result |
| :--- | :--- |
| Install | Pass. No extra step: `POOL=on` is one line in the same config file |
| Running parts | Pass. PgDog is in the same package, and is started, stopped, upgraded, logged and checked with the rest |
| Replace a dead site | Pass, as nothing is added: PgDog keeps no data. Not run again with the pool |
| Troubleshoot | Pass. A stopped or frozen PgDog is named with its site, and so is a pool that is full. The other faults were run again with the pool on, except the full disk |

## Limits

- **Not run yet:** real servers, the real image, and distances between sites. Backups and storage faults weren't repeated with the pool.
- **Reads from a standby can be slightly old.** In the [shop app](app-test-results.md), 4 of about 5,150 looks at an order that was just placed found nothing. Read from the leader where that matters.
- `LISTEN` and `NOTIFY` need port 5432. So does anything that must keep session state between transactions.
- **Apps on a database server itself have to use port 6432** when the pool is on. Port 5432 asks them for a certificate, because the pool logs in from the same address.
- More app logins mean fewer connections for each, because the room is shared evenly.
- PgDog is young. The bundle pins one tested version, and an app can go back to port 5432 at any time.
