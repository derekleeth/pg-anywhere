# Backups on a Garage cluster

**The [Patroni bundle](patroni-security-and-backups.md) can keep its backups on our own servers, in a [Garage](https://garagehq.deuxfleurs.fr/) S3 cluster at three sites. Every restore was exact, also after losing storage sites.** The price is simplicity: set up by hand as in this test, Garage adds two services per storage site and doesn't pass the [simplicity test](simplicity-test.md). It would have to become part of the bundle.

Measured on 2026-12-29 on one laptop with simulated distances: Garage 2.6.0, Caddy 2.11.9, pgBackRest 2.60.2. The storage was at A, B and D, with three full copies. D has no database. Setup and scripts: [prototypes/patroni](../prototypes/patroni/README.md).

## What happens when storage is lost

Every row of every restored table was compared with the original (`storage.sh`).

| What was lost | Result |
| :--- | :--- |
| One site, or only Garage at one site | Backups and restores go on. The site catches up by itself in 11 to 16 minutes. |
| Two sites | Backups pause and the database keeps working. They resume when the sites are back. |
| One server for good | A new empty one fills itself in about 10 minutes, see [the trap](#replacing-a-dead-storage-server) |
| Two servers for good | A restore from the last copy works after setting `consistency_mode = "degraded"` there |
| All three killed at once, 10 times, while changes arrive | Nothing lost, no damaged files |
| One site in the middle of a restore | The restore finishes, in 219 s instead of 44 s |
| One site in the middle of a full backup | The backup can fail, but starts again by itself. It was complete after 464 and 542 s in two runs; without a loss, this size takes about 35 to 180 s. |
| All three database sites | Everything back after 111 s |

These databases had 24 to 50 MB, and 1.5 GB in the tests that interrupt a backup or a restore. Catching up takes longer with more data.

## Replacing a dead storage server

**Garage has to be told to forget the dead server.** Otherwise everything looks fine and the new server has all data, but Garage still counts on the dead one for reads. In the test, losing one more site then stopped backups and restores, although two complete copies were left. Garage's [recovery page](https://garagehq.deuxfleurs.fr/documentation/operations/recovering/) doesn't mention this step.

Anything that automates this, such as the planned [single binary](https://github.com/derekleeth/pg-anywhere/issues/17), has to do all of these:

1. Start the new server with the same configuration and `rpc_secret`. Then on a server that works: `garage node connect <new id>@<address>:3901`
2. `garage layout assign <new id> --replace <old id> -z <zone> -c <capacity>`
3. `garage layout apply --version <n>`. `garage layout show` prints the number. Without it, nothing is applied.
4. **`garage layout skip-dead-nodes --version <n>`**, with the same number. Only for a server that is lost for good, and while the other sites can be reached.
5. Check that `garage layout history` says "single live layout version". As long as it says "Draining", the cluster can't lose another site.

`storage.sh replace d` does this and then takes away another site. [The failed run without step 4](../prototypes/patroni/results/storage/replace-d-not-forgotten.txt) is kept with the results.

## What Garage adds

| | Added by Garage, set up by hand |
| :--- | :--- |
| Services per storage site | 2: Garage, and Caddy in front of it. Garage has no HTTPS of its own, and pgBackRest requires it. |
| Files per storage site | 5: two configuration files, a certificate, its key, and a secret that all sites share |
| Commands, once | 9 to join the servers and create the bucket and its key, plus one for the certificate |
| In the bundle's config file | 1 line: `BACKUP_S3_HOSTS`, the addresses of the storage servers |
| Memory | About 100 MB per site during a 1.5 GB backup, for both services together |

| Simplicity check | With Garage by hand |
| :--- | :--- |
| Install, running parts | **Fail:** more than one configuration file and more than one service per site |
| Replace a dead site | **Fail** for a storage site: the steps above have to be run on a server that still works |
| Troubleshoot | **Pass:** `pgha status` names the storage site that is down, and tells it apart from one that runs but has lost contact with the others |

**The way to pass** is to put Garage and its HTTPS into the bundle, with their keys and certificates derived from `CLUSTER_KEY` as for the other parts. A storage site would then need the same package and config file as a database site. This isn't built.

## Speed

- A copy of a small database at C takes 38 to 47 s. It took about 5 s when the storage was a test server without any distance. pgBackRest reads hundreds of small pieces one after another, and each has to be confirmed by a second storage site. For 1.5 GB it took 39 to 45 s, so this hardly depends on the size.
- That comes from storing only the changed parts of files. Turning it off makes such a restore faster (8 instead of 39 s), but the daily backup after 100 small updates grew from 4 MB to 749 MB. It stays on.
- With a storage site down, a small restore took 82 to 94 s, since every read then needs the farthest site.
- When a site goes silent, new changes reach the storage 62 to 95 s later than usual. Garage needs about 75 s to give up on that site.
- A full backup of 1.5 GB took 33 to 46 s on an idle cluster, and 136 to 184 s right after loading that data.

## Changes in the bundle

- **It skips a storage site that is down.** pgBackRest alone waits long for each request to a silent server: a restore took 112 s instead of 44 s. Each site now checks all storage servers every 5 s and uses the fastest that works.
- **It asks Garage whether it is ready.** At first, a site that had just come back was used at once and answered with errors, since it hadn't reached the others yet. The check now uses Garage's `/health`.
- **Garage listens on a socket file, not on a port.** Over TCP, every small read took about 40 ms longer.
- **Garage uses SQLite** for its own data. The default, LMDB, can be damaged by a power cut according to its documentation.

- **The addresses of all storage servers are in Garage's configuration** (`bootstrap_peers`). Garage saves them by itself only about a minute after it starts. When all three were stopped earlier than that, right after the setup, they didn't find each other again and the storage stayed unavailable. An automated setup has to write them down too.

The earlier tests were repeated with Garage: no acknowledged write was lost in 8 leader failures, all restore tests were exact, and all 13 attempts to get in without the key or a password were refused.

## Missing before real use

- Only simulated sites on one laptop so far. A real power cut wasn't tested; a sudden restart of the whole laptop's test setup was, and everything came back.
- Backups can be deleted by anyone with the storage key. Garage can't make them undeletable.
- No upgrade of Garage was tried, and its disk filling up wasn't either.
