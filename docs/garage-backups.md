# Backups on a Garage cluster

**The [Patroni bundle](patroni-security-and-backups.md) keeps its backups on our own servers, in a [Garage](https://garagehq.deuxfleurs.fr/) S3 cluster at three sites. Garage is part of the bundle: a storage site needs the same package and the same config file as a database site, and nothing else. Every restore was exact, also after losing storage sites, and the bundle passes the [simplicity test](simplicity-test.md).**

Measured on 2026-12-30 on one laptop with simulated distances: Garage 2.6.0, Caddy 2.11.9, pgBackRest 2.60.2. A and B kept a full copy beside their database, and D has only backup storage. C has only a database. Setup and scripts: [prototypes/patroni](../prototypes/patroni/README.md).

## How to turn it on

One line in the config file, which is the same at every site:

```
STORAGE="a@192.0.2.11 b@192.0.2.12 d@192.0.2.14"
```

The rest happens by itself. 44 s after starting four empty servers, the database was running, the storage was set up and `pgha status` said "all good". The storage can be on the database servers or on servers of its own. It needs exactly three, and any two of them are enough.

## What happens when storage is lost

Every row of the restored test table was compared with the original (`storage.sh`). In the 1.5 GB table, the rows were counted.

| What was lost | Result |
| :--- | :--- |
| One site, or only Garage at one site | Backups and restores go on. The site has caught up 22 to 111 s after it's back, and with 1.5 GB of new data after 2 to 10 minutes. |
| Two sites | Backups pause and the database keeps working. They resume when a site is back. |
| One server for good | A new empty one with the same config file has a full copy after 57 to 64 s. Restores work meanwhile. |
| Two servers for good | One new empty server is enough to restore from the last full copy. With both replaced, there were three copies again after 51 s. |
| Garage killed at all three sites at once, 10 times, while changes arrive | Nothing lost, no damaged files |
| One site in the middle of a restore | The restore finishes, in 231 s instead of 43 s |
| One site in the middle of a full backup | One such backup finished late, after 240 s. One failed after 327 s; that test ran pgBackRest directly. The bundle starts a failed backup again by itself: with `pgha backup`, it was complete after 474 s. Without a loss, this size took 189 to 202 s. |
| All three database servers, with the storage intact | A new empty cluster took back the last state, and was whole again 118 s after the loss |

These databases had 24 to 50 MB, and 1.5 GB in the tests that interrupt a backup or a restore. Filling and catching up take longer with more data.

## Replacing a dead storage server

Start the new server with the same package and config file. There is nothing to do on the other servers.

With Garage alone, this takes [five commands on a server that still works](https://github.com/derekleeth/pg-anywhere/blob/e4d3c3c/docs/garage-backups.md#replacing-a-dead-storage-server), and one of them is easy to miss: Garage has to be told to forget the dead server. The bundle avoids that instead of automating it. A Garage server's identity is a key file, and the bundle makes that file from `BACKUP_KEY` and the site's name. So the new server is the same server to Garage, and there is nothing to forget.

An empty server with a known identity could answer that there are no backups. So until it has a full copy, it refuses all requests, the sites use the other two, and `pgha status` says that it is being filled.

## Simplicity test

| Check | Limit | Garage by hand | In the bundle |
| :--- | :--- | :--- | :--- |
| Install | 5 steps, 1 file per site | Fail: 5 more files per storage site and 10 commands | **Pass:** the same 5 steps as without storage, and 1 more line in the file |
| Running parts | 1 service besides Postgres, or a bundle | Fail: 2 more services per storage site | **Pass** as a bundle: one package, one file, one command to start, one status command, one log |
| Replace a dead site | 5 steps on the new server | Fail: 5 commands on another server | **Pass:** the same 5 steps |
| Troubleshoot | Names the site and part | Pass | **Pass:** 11 of 11 faults, among them Garage frozen at one site and a wrong key at a storage site. The full disk wasn't tested. |

As before, the steps were counted and not carried out on separate real servers.

Garage and Caddy together used about 110 MB of memory per site. While another site was silent during a 1.5 GB backup, Garage alone reached 314 MB. They add about 120 MB to the package. Caddy is there because Garage has no HTTPS of its own and pgBackRest requires it.

## Speed

- A copy of a small database at C takes 40 to 47 s, and one of 1.5 GB about as long. pgBackRest reads hundreds of small pieces one after another, and each has to be confirmed by a second storage site.
- That comes from storing only the changed parts of files. Turning it off makes such a restore faster (8 instead of 39 s), but the daily backup after 100 small updates grew from 4 MB to 749 MB. It stays on.
- With a storage site down, a small restore took 84 to 101 s, since every read then needs the farthest site.
- When a site goes silent, new changes reach the storage 1 to 3 minutes later than usual. Garage needs about 75 s to give up on that site, and Postgres pauses for a minute between its tries.
- A new or returning server gets its files at once. Garage alone waits 10 minutes before it fetches them, so catching up took 11 to 16 minutes before.

## What the bundle takes care of

- **Each site uses only storage servers that can do their work**, the fastest first. It checks all of them every 5 s. pgBackRest alone waits long for each request to a silent server.
- **All storage servers' addresses are in Garage's configuration.** Garage saves them by itself only about a minute after it starts. If all three stop before that, they don't find each other again.
- **Garage listens on a socket file, not on a port.** Over TCP, every small read took about 40 ms longer.
- **Garage uses SQLite** for its own data. The default, LMDB, can be damaged by a power cut according to its documentation.
- **All of Garage's keys come from `BACKUP_KEY`**, and Caddy uses the site's certificate. Attempts to use the storage without the key, without encryption or with a wrong Garage secret were refused.

The earlier tests were repeated with the storage built in: no acknowledged write was lost in 9 leader failures, all restore tests were exact, and all 16 attempts to get in without a key or a password were refused.

## Missing before real use

- Only simulated sites on one laptop so far. A real power cut wasn't tested.
- **`BACKUP_KEY` can't be changed later**, since the storage servers' identities depend on it. Neither can the names in `STORAGE`. A new address for the same name should work, but wasn't tested.
- Backups can be deleted by anyone with the config file. Garage can't make them undeletable.
- If a dead server is replaced within about 5 minutes, filling the new one takes about 10 minutes, because Garage still waits for the dead one.
- After losing a site in mid-backup, about 70 files that no backup uses were left at some storage sites. They only take up space, but it isn't known whether Garage removes them later.
- No upgrade of Garage was tried, and its disk filling up wasn't either. `pgha status` warns when the storage disk is 90% full.
