# Patroni bundle prototype

Three simulated sites. Each runs one container with PostgreSQL 18, Patroni 5.0.0 and etcd 3.7.5, all managed by `node/pgha`. **For testing only:** etcd and the Patroni API have no passwords or TLS. Results: [docs/patroni-results.md](../../docs/patroni-results.md).

You need Docker with Compose v2, and bash (Git Bash on Windows). It uses the same addresses as `bench/bench.sh` and the pg_replica prototype, so run only one of them at a time.

```bash
bash proto.sh up       # start it; config files with random test passwords are created in run/, which git ignores
bash proto.sh status   # what `pgha status` says
bash proto.sh down     # remove the containers and their data
```

| Script | What it tests |
| :--- | :--- |
| `test.sh failover kill\|dead\|isolate\|uneven\|freeze\|hang\|cut` | One failure while apps write, then looks for every acknowledged row |
| `test.sh steady 60` | No fault. `AB`, `AC` and `BC` set the round trips in ms at `proto.sh reset` |
| `test.sh replace`, `test.sh wal` | Replacing a dead site; how much WAL the leader keeps |
| `switch.sh` | Moving the leader on purpose while apps write |
| `faults.sh` | The troubleshooting check of the [simplicity test](../../docs/simplicity-test.md) |

`test.sh` runs the scripts of the [pg_replica prototype](../pg-replica/README.md), so both took the same tests. `results/` has the raw output; directory names start with the UTC time.
