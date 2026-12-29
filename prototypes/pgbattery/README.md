# pgBattery prototype

Three simulated sites. Each runs one container with PostgreSQL 18 and [pgBattery](https://github.com/electricapp/pgbattery), built from a pinned commit. **For testing only:** pgBattery has no passwords, so its ports are reachable only inside the test network. Results: [docs/pgbattery-results.md](../../docs/pgbattery-results.md).

You need Docker with Compose v2, and bash (Git Bash on Windows). The first build compiles pgBattery and takes several minutes. It uses the same addresses as `bench/bench.sh` and the other prototypes, so run only one of them at a time.

```bash
bash proto.sh up       # start it; config files and a random management token are created in run/, which git ignores
bash proto.sh status   # what `pgbattery status` says
bash proto.sh down     # remove the containers and their data
```

| Script | What it tests |
| :--- | :--- |
| `test.sh failover kill\|dead\|isolate\|uneven\|freeze\|hang\|cut` | One failure while apps write, then looks for every acknowledged row |
| `test.sh steady 60` | No fault. `AB`, `AC` and `BC` set the round trips in ms at `proto.sh reset` |
| `test.sh replace`, `test.sh wal` | Replacing a dead site; how much WAL the leader keeps |
| `switch.sh` | Moving the leader on purpose while apps write |
| `cancel.sh` | What an app is told when it cancels a commit that no standby confirms |
| `faults.sh` | The troubleshooting check of the [simplicity test](../../docs/simplicity-test.md) |

`test.sh` runs the scripts of the [pg_replica prototype](../pg-replica/README.md), so all prototypes took the same tests. `results/` has the raw output; directory names start with the UTC time.
