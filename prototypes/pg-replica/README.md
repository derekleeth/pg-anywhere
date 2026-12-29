# pg_replica prototype

Three simulated sites with PostgreSQL 18 and pg_replica 0.7.7, and an app client at A and B. **For testing only:** it loses acknowledged writes. Results: [docs/pg-replica-results.md](../../docs/pg-replica-results.md).

You need Docker with Compose v2, and bash (Git Bash on Windows). It uses the same addresses as `bench/bench.sh`, so don't run both at once.

```bash
bash proto.sh up                  # start; test passwords are created in .env, which git ignores
SYN_RETRIES=2 bash proto.sh reset # start again empty; most results used this setting
bash proto.sh down                # remove the containers and their data
```

| Script | What it tests |
| :--- | :--- |
| `failover.sh kill\|dead\|isolate\|uneven\|freeze\|cut` | One failure while apps write, then looks for every acknowledged row |
| `steady.sh 60` | No fault: does it stay stable? `AB`, `AC` and `BC` set the round trips in ms at `proto.sh reset` |
| `faults.sh` | The troubleshooting check of the [simplicity test](../../docs/simplicity-test.md) |
| `replace.sh` | Replacing a dead site |
| `wal.sh` | How much WAL the leader keeps |

The full disk needs a small one: `export SMALL_DISK=1`, then `bash proto.sh reset` and `bash faults.sh disk`.

The configuration for each site is in `node/site-*.conf`. `node/node.sh` is our own glue: it does the install steps that pg_replica leaves to the operator, and restarts Postgres. `results/` has the raw output; directory names start with the UTC time.
