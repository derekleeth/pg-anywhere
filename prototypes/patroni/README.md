# Patroni bundle prototype

Three simulated sites with a database, A to C, and D with only backup storage. Each runs one container with PostgreSQL 18, Patroni 5.0.0, etcd 3.7.5, pgBackRest 2.60.2, Garage 2.6.0, Caddy 2.11.9 and, with `POOL=on`, PgDog 0.1.69, all managed by `node/pgha` with [one config file](node/pgha.conf.example). Traffic between sites is encrypted. The [Garage](https://garagehq.deuxfleurs.fr/) storage at A, B and D keeps the backups. **Not ready for real data yet.** [Deployment guide](../../docs/deployment-guide.md). [Package for real servers](release/README.md). Results: [failover](../../docs/patroni-results.md), [encryption and backups](../../docs/patroni-security-and-backups.md), [backups on Garage](../../docs/garage-backups.md), [app test](../../docs/app-test-results.md), [connection pool](../../docs/connection-pool.md).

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
| `alerts.sh start`, then `alerts.sh switch\|leader\|cut\|two\|...` | Which alerts arrive in Slack and by email, using stand-ins for both. Needs `ALERTS=on` at `proto.sh up` or `reset` |
| `test.sh replace`, `test.sh wal` | Replacing a dead site; how much WAL the leader keeps |
| `switch.sh` | Moving the leader on purpose while apps write |
| `security.sh` | Getting in without the key or a password |
| `backup.sh moment\|gap\|chain\|replace\|lost\|load\|queue` | Restoring backups, and comparing every row |
| `storage.sh whole\|cut\|garage\|two\|during\|retry\|back\|replace\|one\|new\|kill` | Losing, replacing and killing storage sites, and comparing every restored row |
| `app.sh run switch\|kill\|site\|freeze\|hang\|nostandby` | What a FastAPI app and its users notice, with five ways to connect. `app.sh up` first |
| `migrate.sh together\|transaction\|index\|compat` | Alembic: two instances at once, a leader failure halfway, and the compatibility check |
| `pool.sh many\|apps\|login\|cancel\|limit` | The connection pool: 500 connections, SQLAlchemy and Alembic, logins, canceled commits, and what `status` says when it is full |
| `guard.sh once\|hold\|pgha\|short\|pause\|wake\|dead\|crash\|load` | [Stopping Postgres when Patroni freezes](../../docs/patroni-guard.md) |
| `faults.sh` | The troubleshooting check of the [simplicity test](../../docs/simplicity-test.md) |

`test.sh` runs the scripts of the [pg_replica prototype](../pg-replica/README.md), so both took the same tests. The app of [app/](app/) takes the place of the test clients: run `proto.sh reset` before going back to the other tests.

`results/` has the raw output; directory names start with the UTC time. Names that begin with 01 or 02 are from the first version, without encryption and backups. The later ones don't include the logs of single writes. With the storage built in: `062650`, `062821`, `063007`, `063152`, `063325`, `063455`, `063626`, `063848`, `063944`, `085455` and `085634`. Those from 22 on used a Garage cluster set up by hand, and the others a single S3 server. Names with `-app-` are from `app.sh`, and end with how the app looked up a retried order (`read` is the version that loses some). `BACKUPS=off` leaves out the backups, and `POOL=off` the connection pool. The failover tests go through the pool with `WRITER_ARGS="--port 6432"`, and the app with `DB_PORT=6432`.
