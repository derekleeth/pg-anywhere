# Patroni bundle prototype

Three simulated sites. Each runs one container with PostgreSQL 18, Patroni 5.0.0, etcd 3.7.5 and pgBackRest 2.60.2, all managed by `node/pgha` with [one config file](node/pgha.conf.example). Traffic between sites is encrypted, and backups go to a small S3 server that is part of the test. **Not ready for real data yet.** Results: [failover](../../docs/patroni-results.md), [encryption and backups](../../docs/patroni-security-and-backups.md).

You need Docker with Compose v2, and bash (Git Bash on Windows). It uses the same addresses as `bench/bench.sh` and the pg_replica prototype, so run only one of them at a time.

```bash
bash proto.sh up       # start it; config files with random test keys are created in run/, which git ignores
bash proto.sh status   # what `pgha status` says
bash proto.sh down     # remove the containers and their data
```

| Script | What it tests |
| :--- | :--- |
| `test.sh failover kill\|dead\|isolate\|uneven\|freeze\|hang\|cut` | One failure while apps write, then looks for every acknowledged row |
| `test.sh steady 60` | No fault. `AB`, `AC` and `BC` set the round trips in ms at `proto.sh reset` |
| `test.sh replace`, `test.sh wal` | Replacing a dead site; how much WAL the leader keeps |
| `switch.sh` | Moving the leader on purpose while apps write |
| `security.sh` | Getting in without the key or a password |
| `backup.sh moment\|gap\|chain\|replace\|lost\|load\|queue` | Restoring backups, and comparing every row |
| `faults.sh` | The troubleshooting check of the [simplicity test](../../docs/simplicity-test.md) |

`test.sh` runs the scripts of the [pg_replica prototype](../pg-replica/README.md), so both took the same tests. `results/` has the raw output; directory names start with the UTC time. Names that begin with 01 or 02 are from the first version, without encryption and backups. The later ones don't include the logs of single writes. `BACKUPS=off` leaves out the backups.
