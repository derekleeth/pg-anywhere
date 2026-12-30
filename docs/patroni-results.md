# Patroni bundle results

**The bundled Patroni setup lost no acknowledged writes in 26 leader failures, and it passes the [simplicity test](simplicity-test.md) as a bundle.** It works at 70 and 150 ms round trips. The price is a pause of 20 to 28 s for writes at the new leader when the old one dies without warning, and three programs beside Postgres inside the bundle.

Measured on 2026-12-28 with three simulated sites on one laptop, with PostgreSQL 18.6, Patroni 5.0.0 and etcd 3.7.5. Round trips were 14 ms (A–B), 30.5 ms (A–C) and 31.9 ms (B–C) unless noted. The tests and apps are the ones that [pg_replica](pg-replica-results.md) failed. Setup and scripts: [prototypes/patroni](../prototypes/patroni/README.md).

## What was built

One container image per site holds Postgres, Patroni, etcd and `pgha`, a script of about 300 lines from this repository. `pgha` turns one config file into the settings of all three, keeps them running, puts their logs in one stream, and offers `pgha status` and `pgha switch <site>`. There is no proxy: apps list all three servers in their connection string.

Patroni runs with `synchronous_mode: quorum` and `synchronous_mode_strict`, so a commit always waits for a second site. A silent leader is replaced after `TTL` = 20 s, the shortest that Patroni allows.

## Failover

| What happened to the leader | Runs | Acknowledged rows lost |
| :--- | ---: | ---: |
| Server killed | 5 | 0 |
| Site cut off, links back together | 7 | 0 |
| Site cut off, links back 3 or 10 s apart | 5 | 0 |
| Server frozen | 5 | 0 |
| Only Patroni frozen, Postgres still running | 4 | 0 |
| **Total** | **26** | **0** |

- Four of these runs had 70 or 150 ms between all sites. Faults lasted 24 to 63 s.
- **The cluster became whole again by itself in 25 of 26 runs**, 12 to 34 s after the fault. In the other one, the old leader couldn't rejoin because of a missing line in our own Patroni settings. That was fixed for all later runs.
- Cutting one link between two sites changed no leader and lost nothing. But with the leader at C and the A–C link cut, apps at A couldn't write for 61 s, because they connect to the leader directly.
- **A planned move** with `pgha switch` paused writes for 2.8 s, there and back, and lost nothing. Transactions in progress failed, so apps must reconnect.
- After a cut-off the new leader was often C, the site without apps, although it has the lowest priority: Patroni prefers the standby with the most data. `pgha switch` moves it back.

### When only Patroni freezes

This is the riskiest case. The old Postgres keeps running and still calls itself leader, while a new one is elected. Nothing was lost in 4 runs, since the standbys leave the old leader and it can't confirm commits alone. *Not measured:* there may be a short moment between the election and the last standby leaving. Patroni recommends a hardware or kernel watchdog, which restarts such a server. The test didn't use one. Since then, the bundle has [a guard](patroni-guard.md) that stops such a Postgres.

### How long writes stop

| Case | psycopg, psycopg2, SQLAlchemy with psycopg | asyncpg |
| :--- | ---: | ---: |
| Server killed, stays dead for 51 s | 28 s | 28 s at B, 51 s at A |
| Server killed, back after 25 s | 23 to 25 s | 23 to 24 s |
| Only Patroni frozen | 24 to 28 s | 24 to 28 s |
| Site or server silent for about 51 s | up to 57 s | up to 59 s |
| Site cut off, app gives up after 5 s | 26 s | 26 s at A, 34 s at B |

- **Apps need a timeout.** A new leader was ready after 20 to 28 s, but an app that waits on an open connection to a silent server doesn't notice. With psycopg, `tcp_user_timeout=5000` cured this for a cut-off site. It didn't for a frozen server, whose network still answers. asyncpg's `command_timeout=5` works for both.
- asyncpg at A waits longer when the first server in the list is dead, because its connection timeout covers all servers together.

## Distance

| Round trip between all sites | 60 s without a fault | Leader failures |
| ---: | :--- | :--- |
| 14 / 30.5 / 31.9 ms | Write p50 18 ms at the leader's site, 60 ms at B | See above |
| 70 ms | Write p50 74 ms at the leader's site, 284 ms at B | 2, nothing lost |
| 150 ms | Write p50 167 ms at the leader's site, 625 ms at B | 2, nothing lost |

The leader didn't change in any run without a fault. etcd's heartbeat is set to 150 ms and its election timeout to 1.5 s for these distances.

## Simplicity test

| Check | Limit | The bundle | Patroni and etcd as they ship |
| :--- | :--- | :--- | :--- |
| Install | 5 steps, 1 file per site | **Pass:** 4 steps, 1 file | Fail: about 7 steps, 2 files |
| Running parts | 1 service besides Postgres, or a bundle | **Pass** as a bundle | Fail: Patroni and etcd |
| Replace a dead site | 5 steps on the new server | **Pass:** the same 4 steps | Fail: also needs etcd commands at another site |
| Troubleshoot | Names the site and part | **Pass:** 8 of 8 faults | Not tested |

The right column was counted from the documentation, not carried out.

**Install steps** at every site: install Docker, load the image, edit `/etc/pgha.conf`, start the container. The file is the same everywhere except for `SITE`. The steps were counted from the prototype, not carried out on separate real servers.

**Replacing a site** took 18 and 21 s with an almost empty database. The new server took over its etcd place and copied the data without help. No write failed at the other sites, and the longest pause was 0.96 s. The first try got stuck for minutes, because Patroni's default copy waits for a slow checkpoint; the bundle now asks for a fast one.

**Troubleshooting.** `pgha status` gave the same answer at both working sites, about 25 s after each fault at C:

| Fault | What the command said |
| :--- | :--- |
| Postgres stopped | Nothing to report: Patroni started it again within 10 s |
| Postgres can't start | `site c: Postgres is stopped or frozen`, with the error that names the missing file |
| etcd frozen | `site c: etcd is stopped or frozen` |
| Patroni frozen | `site c: Patroni is stopped or frozen` |
| pgha frozen | `site c: pgha has stopped reporting` |
| Link A–C cut | `link between sites c and a: down, although both sites work` |
| Standby far behind | `site c: its Postgres is 88 MB behind the leader` |
| Disk full | `site c: the disk is 100% full`, plus etcd and Postgres stopped with "No space left on device" |
| Wrong replication password | `site c: its Postgres doesn't receive changes from the leader`, with `password authentication failed for user "replicator"` |

In the same output, a site with a frozen etcd or Patroni still shows as "standby, up to date", since its Postgres is.

## Weight

| | At the leader, idle |
| :--- | ---: |
| etcd | 40 MB |
| Patroni | 41 MB |
| pgha | 24 MB |
| CPU, everything including Postgres | 5% of one core |
| Image, compared with `postgres:18` | 830 MB, 180 MB more |

## Missing before real use

Encryption, passwords and backups were missing here and [have been added since](patroni-security-and-backups.md).

- No monitoring or alerts, and upgrades weren't tried. A watchdog was missing too and [has been added since](patroni-guard.md).
- Patroni's own [warning about canceled commits](failure-modes.md#client-disconnects-or-cancels-during-commit) applies here too.
- `pgha` is new code that this project would have to maintain.

## Limits

- One laptop, containers instead of servers, constant delay and no packet loss. A "killed" server kept what Linux had cached, unlike in a power cut.
- 26 runs show that this setup is much safer than pg_replica in the same tests, not that it can never lose a write.
- Rows were written one at a time, and the database was almost empty.
- pg_replica's faults lasted 13 to 23 s. Here most lasted longer, because Patroni needs 20 s to replace a leader. Two runs used the shorter fault.
