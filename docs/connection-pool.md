# Connection pool results

**The [Patroni bundle](patroni-results.md) can run [PgDog](https://github.com/pgdogdev/pgdog), so that many app connections share a few database connections.** It lost no confirmed write in 40 failure runs, 19 of them on the laptop. It is off by default, and one line in the config file turns it on. How to use it: [deployment guide](deployment-guide.md#use-the-connection-pool).

Tested on 2026-12-30 with PgDog 0.1.69, PostgreSQL 18, SQLAlchemy 2.1.10, Alembic 1.20.1, psycopg 3.3.11, psycopg2 2.9.13 and asyncpg 0.32.0. **Two setups:** the real bundle on one laptop with simulated distances between the sites (*laptop*), and the same program versions on one cloud server without distances (*cloud*). No real servers yet.

## What it does for an app

| 500 app connections at once, `max_connections` = 100 | Directly | Through the pool |
| :--- | ---: | ---: |
| Got a connection, on the laptop | 89 | **500** |
| Got a connection, in the cloud | 73 | **500** |
| Most database connections in use, on the laptop | 95 | 29 |

The apps wrote one short transaction per second each. The pool helps with many connections that are mostly idle. It can't help when all of them work at the same time: then they wait, and after 5 seconds they get an error.

**Reads from the standbys:** read-only transactions go to a standby, and the one at the same site comes first. With SQLAlchemy that is [one extra engine](deployment-guide.md#use-the-connection-pool). Everything else goes to the leader.

## Two leaders at once

PgDog's own documentation warns that [it can't protect against two leaders](https://docs.pgdog.dev/features/load-balancer/replication-failover/). In the bundle it doesn't have to: a commit is confirmed only when a second site has it, and an old leader without a second site can't confirm any. PgDog only has to pass on what Postgres says, and to find the new leader. When two servers claim to lead, it takes the one that was promoted last.

Five drivers wrote from apps at A (the leader) and B. Every confirmed write was looked up afterwards, and none was missing. This is the longest time without writes, in seconds. The faults lasted 32 to 62 seconds. In the cloud there were no distances between the sites.

| What failed | Pool, laptop | Directly, laptop | Pool, cloud |
| :--- | :--- | :--- | :--- |
| The leader's server is killed or stays dead | 21 to 31; asyncpg at A 37 to 55 | 24; asyncpg at A 49 | 15 to 35; asyncpg at A up to 49 |
| The leader's server freezes, but its network still answers | asyncpg at B 22 to 26, the others 56 | asyncpg at B 22, the others 49 | asyncpg at B 20, the others 48 |
| The database server at A is cut off: apps at B | 21 to 26 | 24; asyncpg 44 | 20 to 21 |
| The same: apps at A, which still reach all servers | **50 to 62** | **23** | 48 |
| The link between A and B is cut: apps at B | **11** | **37** | 5 to 11 |
| The link between B and C is cut | Under 1 | Not measured | Under 1 |
| Patroni at the leader freezes | Under 1 with [the guard](patroni-guard.md), 10 to 25 without | Not measured | The same |
| A planned switch | 3 to 4 | Not measured | 2 |

- **The pool is better when only one link breaks.** When PgDog at one site can't reach the leader but another site's can, `pgha` closes the first one after 4 to 10 seconds, and the apps go to the other. It opens again by itself. Before this was built, the pause lasted as long as the fault.
- **The pool is worse when a database server is cut off and its apps aren't.** Such a server can't tell whether the others are down or only out of reach. So its pool stays open, which keeps reads going when two sites are down. An app that lists it first can't write until the link is back.
- **An app must not ask the pool for `target_session_attrs=read-write`.** After a failover the pool can go on calling itself read-only, because it remembers what a server said when it was still a standby. Apps with that setting stayed without a leader for 54 seconds instead of 21.

## The shop app

The [shop app](app-test-results.md) ran on the laptop through the pool, with its order pages reading from a standby. **No confirmed order was lost in 11 runs with a fault and one planned switch.** Its tuned versions could take orders again after 20 to 23 seconds when the leader died, froze or was cut off with its site; at the cut-off site, only when the link was back. A planned switch took 3 seconds.

**A standby can show old data for up to 30 seconds.** In one of the first two runs in which the whole site A was cut off, users at B didn't find about 500 of 690 orders for each version of the app right after placing them. Nothing was lost; the standby was behind.

- **Cause:** Postgres kept a transaction of the cut-off site open at the standby. Such a leftover can hold up all new data there, for 30 seconds at most. Made on purpose in the cloud, it held up the data for about 30 seconds, with the same error message.
- **Fix:** Postgres now ends the sessions of a cut-off site after about 20 seconds. That is about when a new leader takes over, so the leftover is mostly gone before new data arrives.
- **Repeated on the laptop with the fix:** 1 missed look in three runs. In those runs C became the leader and not B, so they aren't an exact repeat.
- **It still applies to your own long reads.** A report that runs on a standby can hold up new data there for up to 30 seconds. That comes from Postgres, with or without the pool.

## Canceled commits

A commit that is canceled while it waits for a second site [stays on the leader alone](app-test-results.md#retries-can-confirm-something-that-gets-lost). With shared connections there is one more danger: the cancel of one app could hit the commit of another, which would then be told that its write is safe.

That didn't happen. While both standbys were frozen, 12 apps canceled 3,695 statements in 20 seconds (in the cloud; the laptop run had the same outcome) beside 5 apps that waited for their commits. None of those commits was confirmed. An app that disconnects during its commit doesn't cancel it either: the row stayed invisible until a standby had it, both directly and through the pool.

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
| Replace a dead site | Pass, as nothing is added: PgDog keeps no data. An empty server at C was whole after 20 seconds |
| Troubleshoot | Pass. A stopped or frozen PgDog is named with its site, and so is a pool that is full or closed. The other faults were run again on the laptop with the pool on, the full disk included |

## Limits

- **Not run yet:** real servers.
- **Most laptop runs used earlier versions of this code,** because fixes were made along the way. A version with all fixes but one, and with the alerts, was built there from scratch. On it ran the alerts test, two failovers (link A to B cut, leader killed) and one restore. The last fix only adds a line to `pgha status` for a standby that stops receiving changes. After it, the troubleshooting faults 1 to 4, 6 and 12 were run again in the cloud, and the security test just before it. The app and storage tests weren't repeated.
- **Reads from a standby can be old,** usually by less than a moment, but see [above](#the-shop-app). Read from the leader where that matters.
- `LISTEN` and `NOTIFY` need port 5432. So does anything that must keep session state between transactions.
- **Apps on a database server itself have to use port 6432** when the pool is on. Port 5432 asks them for a certificate, because the pool logs in from the same address.
- More app logins mean fewer connections for each, because the room is shared evenly.
- PgDog is young. The bundle pins one tested version, and an app can go back to port 5432 at any time.
