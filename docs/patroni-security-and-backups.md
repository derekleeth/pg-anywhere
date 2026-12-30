# Patroni bundle: encryption and backups

**The bundle now encrypts everything between the sites and backs itself up, and it still lost no acknowledged writes, in 43 leader failures.** It still passes the [simplicity test](simplicity-test.md): one container, one config file and one status command per site.

Measured on 2026-12-29 on the same laptop and with the same simulated sites as the [first results](patroni-results.md): PostgreSQL 18.6, Patroni 5.0.0, etcd 3.7.5 and pgBackRest 2.60.2. Setup and scripts: [prototypes/patroni](../prototypes/patroni/README.md).

## Encryption and passwords

All sites have the same `CLUSTER_KEY` in their config file. From it, each site derives the same certificate authority and signs a certificate for itself at every start. There are no certificate files to copy or renew.

| Connection | Encrypted | Who gets in |
| :--- | :--- | :--- |
| etcd, Patroni API and replication between sites | TLS, checked in both directions | Only servers with the key |
| Apps to Postgres | TLS required | Apps with a password |
| Superuser from another machine | TLS | Only servers with the key, never with a password |

**13 of 13 attempts to get in without the key or password were refused** (`security.sh`), such as with no certificate, with one from another key, or without encryption. `pgha ca` prints a certificate with which apps can check that they reach the right servers. All tests ran with that check on.

The key can't be changed yet without stopping all sites. Anyone who has it can take over the cluster, so the config file must be kept private.

## Backups

Setting `BACKUP_TO` to an S3 bucket turns backups on. The leader sends every change to the storage, at least once a minute while there are changes, and takes a backup daily: a full one every week, and otherwise only what has changed. pgBackRest encrypts them with `BACKUP_KEY` before they leave the site. **Keep a copy of the config file somewhere else, since the backups can't be read without that key.**

Restoring has two steps, so that nothing is replaced before someone has looked at it:

1. `pgha copy "2026-12-31 14:05:00"` starts a separate copy of the database as it was then, next to the live one, on port 5433.
2. Fetch the lost rows from it. Or run `pgha use-copy --yes` to replace the database at all sites with it.

| Test (`backup.sh`) | Result |
| :--- | :--- |
| A wrong `DELETE`: copy the moment before it | All rows back, live database untouched |
| Storage away, then the leader dies with changes that weren't backed up | Every row up to the chosen moment |
| The same with two leader failures in a row | A moment under each of the three leaders, all exact |
| Replace the database at all sites | Whole after 26 s; what was replaced could still be copied |
| All three sites lost, new empty servers | Everything back, 89 s after the loss |
| Leader dies during a full backup | No acknowledged write lost; the next backup worked |

Every restored table was compared with the original by row count and checksum. These databases had 24 to 48 MB. With 1.5 GB, a full backup took 20 s and a copy 13 s. On real servers both depend on the size and on the connection to the storage.

**Cost for apps:** while the 1.5 GB backup ran, the median write at the leader's site took 21 to 26 ms instead of 19, in two runs with the final and the previous version. The longest pause was 0.55 s.

### When the storage is away

- Writes go on. After 8 GB of waiting changes (`BACKUP_QUEUE_GB`), the oldest are dropped so that the leader's disk doesn't fill. When the storage is back, `pgha` sends again whatever is still on disk. If something is missing for good, it takes a new full backup, and `pgha status` names the stretch that has gaps.
- With the storage frozen, a new leader was elected just as fast. An old leader needed 41 to 59 s to rejoin, instead of 10 to 29 s.

## Failover, measured again

| What happened to the leader | Runs | Acknowledged rows lost |
| :--- | ---: | ---: |
| Server killed | 15 | 0 |
| Site cut off, links back together | 7 | 0 |
| Site cut off, links back 3 s apart | 5 | 0 |
| Server frozen | 7 | 0 |
| Only Patroni frozen | 6 | 0 |
| Killed during a full backup | 3 | 0 |
| **Total** | **43** | **0** |

- The first 6 ran with encryption only, the others with backups too. In 13 of them the storage was frozen. The code changed between runs, as described below; 6 runs used the final version of the backup code.
- With psycopg, apps at the other sites could write again after 19 to 29 s when the server was killed, about as before.
- A planned move paused writes for 2.6 to 3.9 s, against 2.8 s before.
- Without a fault, the median write at the leader's site took 18 to 19 ms, about the same as the 18 ms without encryption.
- A CI job used about three cores during some of the runs, so small differences in time mean little.

## Faults that the tests found

All are fixed, and the tests that found them are in `backup.sh`, `faults.sh` and `test.sh`:

- **Backups with holes.** After several failovers during a storage outage, a restore stopped at the first gap, while status said "all good". Postgres doesn't archive what the previous leader left behind. The leader now compares the storage with everything that a restore needs. A control run without this step fails, as expected.
- **An outage that looked like an empty storage.** pgBackRest reports success and an empty list when it can't reach the storage, which hid the outage.
- **An old leader that didn't rejoin** for three minutes, because an idle leader wrote nothing that it could catch up to.
- **Passwords that didn't work** with one kind of certificate (Ed25519). The bundle uses ECDSA.

## Simplicity test

| Check | Limit | Result |
| :--- | :--- | :--- |
| Install | 5 steps, 1 file per site | **Pass:** 5 steps at the first site: install Docker, load the image, print keys with `pgha key`, edit the config file, start. 5 at the others, where the keys are copied instead. |
| Running parts | 1 service besides Postgres, or a bundle | **Pass** as a bundle. pgBackRest runs only when needed. |
| Replace a dead site | 5 steps on the new server | **Pass:** the same 5 steps. 34 s with a 1.5 GB database. |
| Troubleshoot | Names the site and part | **Pass:** 9 of 9 faults, among them a wrong key, a storage outage and a wrong storage password. The full disk wasn't tested again. |

Creating the bucket isn't counted. As before, the steps were counted and not carried out on separate real servers.

## Why pgBackRest

It has the MIT license, comes from the same package source as Postgres and does its own encryption. It was [archived in April 2026](https://lwn.net/Articles/1069951/) when its sponsor left, and [has had regular releases](https://pgbackrest.org/release.html) since new sponsors joined in May. If it stops again, the bundle can move to another tool: nothing in Postgres depends on it.

## Missing before real use

- No alerts: someone has to run `pgha status`. Upgrades weren't tried. A watchdog was missing too and [has been added since](patroni-guard.md).
- The daily schedule and the removal of old backups weren't tested over real days.
- The numbers on this page are from a single S3 server on the same machine. Since then, the bundle has [its own backup storage](garage-backups.md) at three sites. Not tried: a real provider or a shared folder.
- `pgha use-copy` needs all working sites to stop for a moment, and free disk space for a second copy.
- `pgha` has grown from about 300 to about 850 lines, which this project would have to maintain.
