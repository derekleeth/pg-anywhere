# pgBattery results

**pgBattery lost no acknowledged writes in 28 leader failures, and apps at the other sites could write again after 5 to 11 s, against 20 to 28 s with the [Patroni bundle](patroni-results.md).** It is also the simplest to run: one program per site besides Postgres. But it isn't ready for real data. It has no passwords, its status command can call a site fine whose Postgres is down, and it is a six-month-old alpha.

Measured on 2026-12-28 with three simulated sites on one laptop, with PostgreSQL 18.6 and [pgBattery](https://github.com/electricapp/pgbattery) built from commit `318eedf`. Round trips were 14 ms (A–B), 30.5 ms (A–C) and 31.9 ms (B–C) unless noted. The tests and apps are the ones that [pg_replica](pg-replica-results.md) failed and the Patroni bundle passed. Setup and scripts: [prototypes/pgbattery](../prototypes/pgbattery/README.md).

## Next to the Patroni bundle

| | pgBattery | Patroni bundle |
| :--- | :--- | :--- |
| Acknowledged writes lost | 0 in 28 leader failures | 0 in 26 leader failures |
| Writes stop when the leader fails, apps at the other sites | 5 to 11 s | 20 to 28 s |
| Planned move of the leader | 3.8 to 5.6 s, by HTTP request | 2.8 s, by command |
| Whole again after a fault | By itself in 28 of 28 runs, in 5 to 11 s | By itself in 25 of 26 runs, in 12 to 34 s |
| Programs per site besides Postgres | 1 | 3, bundled |
| Memory for them at the leader | 25 MB | 105 MB |
| Simplicity test | **Fails** troubleshooting | Passes |
| Passwords for database logins | **None** | Yes |
| Maturity | Alpha, first commit June 2026, no published builds | Patroni and etcd have years of use; our `pgha` script is new |
| License | AGPL-3.0 or commercial | MIT (Patroni), Apache-2.0 (etcd) |

## How it works here

Each site runs one `pgbattery` program, which starts Postgres itself. The three programs elect a leader among themselves with Raft, so there is no etcd. Apps connect to port 5432 of any site, and pgBattery passes the connection on to the leader. A commit waits for one of the two standbys.

All timers were left at their defaults, also for the longer distances.

## Failover

| What happened to the leader | Runs | Acknowledged rows lost |
| :--- | ---: | ---: |
| Server killed | 5 | 0 |
| Site cut off, links back together | 8 | 0 |
| Site cut off, links back 3 or 10 s apart | 6 | 0 |
| Server frozen | 5 | 0 |
| Only pgBattery frozen, Postgres still running | 4 | 0 |
| **Total** | **28** | **0** |

- Four of these runs had 70 or 150 ms between all sites. Faults lasted 17 to 56 s.
- **Six planned moves**, A to B and back, lost nothing. There is no command for a move, only a request to the management API.
- Cutting the A–B link with the leader at A changed no leader and lost nothing. Writes stopped for 10 s at A, and for up to 28 s at B. Cutting A–C with the leader at A wasn't noticeable.
- With the leader at C and the A–C link cut, apps at A could write again after 10 to 33 s through B. asyncpg could not until the link was back, after 44 s. With Patroni all apps at A waited 61 s.

### How long writes stop

| Case | psycopg, psycopg2, SQLAlchemy with psycopg | asyncpg |
| :--- | ---: | ---: |
| Server killed | 7 to 11 s | 7 to 9 s, up to 44 s at the dead site |
| Site cut off | 6 to 10 s | 6 to 9 s, up to 58 s at the cut-off site |
| Only pgBattery frozen | 6 to 7 s | 5 to 7 s |
| Server frozen | 7 s | 7 s |
| Server or pgBattery frozen, apps at that site | As long as it is frozen | As long as it is frozen |

At 70 and 150 ms these took up to 13 s instead of up to 11 s, again without asyncpg at the failed site.

- **Apps at the failed site are the weak spot.** They connect to their local pgBattery first. If it accepts connections but doesn't answer, they hang until it is back: 44 s in a 44 s freeze. Giving up after 5 s (`tcp_user_timeout`, asyncpg's `command_timeout`) didn't help in the one run that tried it.
- asyncpg has one connection timeout for all servers together, so a dead first server in the list uses it up. The Patroni bundle has the same problem.

### A commit that the app cancels

If both standbys are silent and the app cancels its waiting commit, it is told `INSERT 0 1` with a warning, although no other site has the row. This is how [Postgres itself behaves](failure-modes.md#client-disconnects-or-cancels-during-commit), and pgBattery doesn't change it.

## Distance

| Round trip between all sites | 60 s without a fault | Leader failures |
| ---: | :--- | :--- |
| 14 / 30.5 / 31.9 ms | Write p50 18 ms at the leader's site, 60 ms at B | See above |
| 70 ms | Write p50 79 ms at the leader's site, 287 ms at B | 2, nothing lost |
| 150 ms | Write p50 158 ms at the leader's site, 610 ms at B | 2, nothing lost |

These are close to the Patroni bundle's. The leader didn't change in any run without a fault.

## Simplicity test

| Check | Limit | Result |
| :--- | :--- | :--- |
| Install | 5 steps, 1 file per site | **Pass** as the container image we built: 4 steps, 1 file |
| Running parts | 1 service besides Postgres, or a bundle | **Pass:** 1 |
| Replace a dead site | 5 steps on the new server | **Pass:** the same 4 steps, tried for site C |
| Troubleshoot | Names the site and part | **Fail:** see below |

**Install steps** at every site: install Docker, load the image, edit the config file, start the container. They were counted from the prototype, not carried out on real servers. Without an image of our own it takes more work: there are no published builds, so it has to be compiled, and the first start needs a different command at the first site than at the others. Our start script `node.sh` hides that. It also needs a way to tell a new cluster from a lost first site; the prototype uses a shared marker file, which real sites wouldn't have.

**Replacing site C** took 9 and 10 s with an almost empty database. No write failed at the other sites, and the longest pause was 0.8 s.

**Troubleshooting.** `pgbattery status` and `pgbattery doctor`, about 25 s after each fault at C:

| Fault | What the commands said | Named? |
| :--- | :--- | :--- |
| Postgres stopped | Nothing to report: started again within 6 s | Yes |
| Postgres can't start | `HEALTHY` and `All checks passed`. C is `ASYNC` with 0B lag, and a skipped check says that it "has not reported its PostgreSQL version yet" | **No** |
| pgBattery frozen | `HEALTHY`, with C `UNREACHABLE`. `doctor` fails that check | Site only |
| Link A–C cut | At A the same as above. At B, C is only `ASYNC` | **No** |
| Standby far behind | `HEALTHY`, with C 93.2MB behind. `doctor` warns, without the site | Yes |
| Disk full | The same as when Postgres can't start. Disk checks are always skipped | **No** |

- The headline stays `HEALTHY` as long as writes work, so it hides that the next failure would stop them.
- **It repairs more by itself.** With a missing Postgres control file at C, it copied the database again within seconds.
- The wrong-password fault doesn't apply, since there are no passwords.

## Missing before real use

- **No passwords.** Only the `trust` mode works. Anyone who can reach port 5432 or 5434 at any site is a database superuser, and we confirmed this from another site's app container. The settings for passwords exist but are refused at startup.
- **Young.** Version 0.1.0-alpha.1, with almost all commits from one account in six months. Nobody can say yet how it behaves after a year of use.
- **Our own monitoring** would be needed for full disks and stopped Postgres servers.
- **License.** AGPL-3.0 needs a look before this project ships or changes it.
- We didn't try its TLS, backups or upgrades. All three exist.

## Limits

- One laptop, containers instead of servers, constant delay and no packet loss. A "killed" server kept what Linux had cached, unlike in a power cut.
- 28 runs show that it did as well as Patroni in the same tests, not that it can never lose a write.
- Most faults here lasted about 17 s and most Patroni ones 40 s or more, since Patroni needs 20 s to replace a leader. Eleven pgBattery runs used the longer fault.
- Rows were written one at a time, and the database was almost empty.
