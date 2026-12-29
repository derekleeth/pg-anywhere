# pg_replica results

**pg_replica 0.7.7 fails [goal 1](../README.md#goals-in-order): it lost acknowledged writes.** With `pg_replica.synchronous = on`, 6 of 14 runs in which the leader was cut off or frozen lost some. The 4 runs in which the leader's server was killed lost none. It also fails the [simplicity test](simplicity-test.md), and at 70 ms round trips it accepted writes without any quorum.

Measured on 2026-12-28 with three simulated sites on one laptop, PostgreSQL 18.6, and round trips of 14 ms (A–B), 30.5 ms (A–C) and 31.9 ms (B–C) unless noted. The setup and scripts are in [prototypes/pg-replica](../prototypes/pg-replica/README.md). Statements marked *from source* were read in the code of 0.7.7, not tested.

## Failover

Apps at A and B wrote one row at a time through psycopg, psycopg2, asyncpg, and SQLAlchemy with psycopg and asyncpg, with all three servers in the connection string. After each run, every acknowledged row was looked up.

| What happened to the leader | Runs | Runs that lost acknowledged writes | Rows lost | Longest wait of any app |
| :--- | ---: | ---: | :--- | :--- |
| Server killed | 4 | 0 | 0 | 8 to 76 s, see below |
| Site cut off, links back one after the other (about 2 s apart) | 1 | 1 | 1,505 | 24 s |
| Site cut off, links back together | 4 | 0 | 0 | 18 to 19 s |
| Site cut off, links back 3 s apart | 3 | 0 | 0 | 17 to 26 s |
| Site cut off, links back 10 s apart | 4 | 3 | 0, 9, 4, 5 | 18 to 33 s |
| Server frozen for about 16 s | 2 | 2 | 13, 15 | 15 s |

- **After 9 of the 12 cut-offs the cluster didn't become whole again** within the 20 to 60 s that was allowed. In at least one run a standby was stuck for good on the old timeline and needed a new copy.
- In the run that lost 1,505 rows, two sites accepted and acknowledged writes at the same time for about 3 s.
- **An app next to a healthy leader can be unaffected while another is stuck.** With only the A–B link cut and the leader at A, apps at A noticed nothing. Apps at B couldn't write for 28 s, since they connect to the leader directly.
- With only the A–C link cut, one run saw no change. In another, the leader moved from A to B although A could still reach a majority, and the cluster wasn't whole again within 60 s.

### Why writes are lost

After a failover, pg_replica "repoints" a standby by writing the connection string again. That string always lists all sites, so it is the same text as before, and Postgres doesn't restart the standby's WAL receiver (*from source*, and the logs fit). The standby stays attached to the old leader. When the link returns or the server thaws, it confirms commits that the old leader still had waiting. The old leader acknowledges them, and is then rewound, which removes them.

The setting can't fix this. It needs a change in pg_replica: a standby must drop the old leader's stream before the new one accepts writes.

### How long writes stop

| Run | psycopg, psycopg2, SQLAlchemy with psycopg | asyncpg at A |
| :--- | ---: | ---: |
| Server back after 16 s | 18 s | 18 s |
| Server stays dead, Linux defaults | 76 s | 76 s |
| Server stays dead, `tcp_syn_retries = 2` | 13 s | 33 s |
| The same with 60 ms between all sites | 8 to 9 s | 23 s |

- A new leader was chosen in about 7 s, but it couldn't confirm commits: the other standby was still trying to connect to the dead server, which comes first in its list. The Linux setting `net.ipv4.tcp_syn_retries` decides how long that takes.
- asyncpg took longer because the test's 2 s connection timeout covers all hosts together, and the dead one is listed first. In every case the writers found the new leader without a restart.

## Distance

| Round trip between all sites | Result |
| ---: | :--- |
| 14 / 30.5 / 31.9 ms | Stable for 60 s, no elections. Write p50 18 ms at the leader's site, 60 ms at B |
| 40, 50 ms | The cluster forms |
| 60 ms | Stable for 40 s, no elections. Write p50 64 ms at the leader's site, 244 ms at B |
| 70 (3 starts), 71.2, 150 ms (2 starts) | **Never finishes forming, but accepts writes without quorum commit** |

At 70 ms and above, the sites elect a Raft leader but never agree on who leads Postgres. The first leader then becomes writable with `synchronous_standby_names` empty although `pg_replica.synchronous = on`. `replica.status()` says `quorum=true`; the only hint is `decided_primary=0`.

*From source:* a Raft message, including opening its connection, must finish within the 250 ms heartbeat interval. It takes three or more round trips on a new connection. The interval, the 1 to 2 s election timeout and the 2.5 s dead timeout are fixed in the code, so **the timeouts can't be raised**.

Starting at a short distance and raising it later was not tested.

## Simplicity test

As pg_replica ships, without our scripts:

| Check | Limit | Result | |
| :--- | :--- | :--- | :--- |
| Install | 5 steps, 1 file per site | 9 steps and 3 files at the first leader, 8 steps at each other site | Fail |
| Running parts | 1 service besides Postgres | Only a watchdog script, which pg_replica starts itself | Pass |
| Replace a dead site | 5 steps on the new server | 8 steps, the same as installing. Writes continued | Fail |
| Troubleshoot | Names the site and part | Named neither for any of the 7 faults | Fail |

**Install steps.** At the first leader: install the extension; install its system packages; edit `postgresql.conf`; create `.pgpass`; create the Raft directory; edit `pg_hba.conf`; restart; create the replication role; create the extension. At the others: the first five, then empty the data directory, run `pg_basebackup`, and start.

**Replacing a site** took 6 and 7 s in two runs with [our script](../prototypes/pg-replica/node/node.sh), which does those steps in a container with an almost empty database. No write failed and none was lost; the longest pause was 0.95 s.

**Troubleshooting.** `replica.status()` was run at the two working sites, about 12 s after each fault at C:

| Fault | What the command said |
| :--- | :--- |
| Postgres stopped | Word for word the same as when healthy |
| pg_replica's worker frozen | The same as when healthy |
| Watchdog frozen | The same as when healthy |
| Link A–C cut | A changed to `candidate`, and a different leader. Doesn't name the link |
| Standby far behind | The same as when healthy |
| Disk full | The same as when healthy |
| Wrong replication password | The same as when healthy |

The command shows only the site it runs at. Postgres's own `pg_stat_replication` at the leader showed that C was missing or behind in four of the seven, but not why. It didn't show the two frozen helpers.

## Other problems

- **The leader's disk can fill.** pg_replica creates a replication slot per standby, but the standbys don't use them. After about 1.4 GB of writes, the leader kept 1,504 MB of WAL although both standbys had everything and `wal_keep_size` was 512 MB. Setting `max_slot_wal_keep_size` should limit this; not tested.
- *From source:* the Raft port listens on every address, without a password or TLS.
- *From source:* there is no command to move the leader back to its home site. The standby with the most WAL wins, so the leader can end up at the site without apps, as it did in 11 of the 12 cut-off runs.
- It supports only PostgreSQL 18. It is a young project: created in June 2026, with nearly all commits by one person.

## What a bundle would need

A bundle could hide the install steps and add a status command for all sites. It couldn't fix the lost writes or the distance limit, which need changes in pg_replica itself. Such changes would be under its AGPL-3.0 license.

## Limits

- One laptop, containers instead of servers, constant delay and no packet loss. A server was "killed" by killing its container, so data that Linux had cached wasn't lost as in a power cut.
- Few runs of each kind. They show that writes can be lost, not how often it would happen.
- Rows were written one at a time, and the database was almost empty.
- 16 of the 18 leader-failure runs, and all later tests, used `tcp_syn_retries = 2`; see the raw results.
