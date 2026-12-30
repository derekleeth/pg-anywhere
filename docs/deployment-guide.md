# Deployment guide

How the [Patroni bundle](../prototypes/patroni/README.md) works, and how to set it up, use it and look after it on real servers.

**This is a working draft, and the bundle isn't ready for real data yet.** It has only run on simulated servers, never on real ones. The guide changes along with the bundle. Last checked against the code on 2026-12-30.

| | What it covers |
| :--- | :--- |
| **Tested** | Losing the leader (nothing acknowledged was lost in 78 leader failures), replacing a site, encryption, restoring backups, losing storage sites. All simulated on one laptop. |
| **Tried once for this guide** | The commands in [Set it up](#set-it-up), [Change a setting](#change-a-postgres-setting), [When something breaks](#when-something-breaks) and [Restore](#restore-from-backups), on four simulated servers. [How](#how-the-commands-were-checked). |
| **Never tried** | Real servers, a real power cut, installing a newer version, alerts through the real Slack and a real mail server |

Contents: [How it works](#how-it-works) · [Plan](#plan-the-servers) · [Set it up](#set-it-up) · [Connect an app](#connect-an-app) · [Look after it](#look-after-it) · [When something breaks](#when-something-breaks) · [Restore](#restore-from-backups) · [Before real use](#before-real-use)

## How it works

There are three database sites, A, B and C. Each has a full copy of the database. One of them is the **leader** and takes all writes. The other two are **standbys**, which follow it. Three storage servers keep the backups. This guide puts those at A, B and a fourth site, D, that has no database.

```mermaid
flowchart TB
  apps["Apps at any site"]
  subgraph A["Site A"]
    pgA[("Database<br/>leader")]
    stA["Backup storage"]
  end
  subgraph B["Site B"]
    pgB[("Database<br/>standby")]
    stB["Backup storage"]
  end
  subgraph C["Site C"]
    pgC[("Database<br/>standby")]
  end
  subgraph D["Site D"]
    stD["Backup storage"]
  end
  apps -->|"reads and writes"| pgA
  pgA ==>|"every change"| pgB
  pgA ==>|"every change"| pgC
  pgA -.->|"backups, a full copy at each"| stA
  pgA -.-> stB
  pgA -.-> stD
```

### One package per server

Every server runs the same container with one config file, and only the `SITE` line differs. A script called `pgha` starts the parts inside, restarts them if they stop, and reports on all of them. You normally deal only with `pgha`.

| Part | Its job | Runs at |
| :--- | :--- | :--- |
| PostgreSQL 18 | The database, unmodified | A, B, C |
| Patroni | Decides when a standby takes over, and carries it out | A, B, C |
| etcd | The shared record of who leads. It needs two of the three sites to agree | A, B, C |
| pgBackRest | Makes, encrypts and restores backups. Runs only when needed | A, B, C |
| Garage | The backup storage, which speaks the S3 protocol | A, B, D |
| Caddy | HTTPS in front of Garage | A, B, D |
| PgDog | Optional: shares database connections between many app connections | A, B, C |

### What happens to a write

1. The app sends the write to the leader, wherever the app is.
2. The leader saves it and sends it to both standbys.
3. As soon as **one** standby has it on disk too, the app is told that the commit succeeded.

So a confirmed write is always at two sites, and losing any one site can't lose it. The price is one round trip between the leader and its nearest standby per commit. Apps at another site also pay a round trip to the leader for every statement, so the leader belongs where the busiest apps are.

### What happens when the leader dies

1. The other two sites hear nothing for 20 seconds.
2. If both agree, the one with the most data becomes the leader. When they are level, a site in `LAST_RESORT` comes last.
3. Apps reconnect and find the new leader. In the tests, writes stopped for about 20 to 30 seconds in most cases, and for up to a minute when a server went silent and the app had no timeout.
4. When the old leader comes back, it becomes a standby by itself.

Transactions that were open at that moment fail, and the app has to run them again. **The leader doesn't move back by itself.** [One command](#move-the-leader) does that.

With only one database site left, there is no second site to confirm a write, so writes stop until another site is back. That is on purpose.

### What the backups are for

Standbys copy mistakes too: a wrong `DELETE` reaches all three sites within milliseconds. Backups let you go back to any moment of the last 14 days or more.

- The leader sends its changes to the storage at least once a minute, takes a backup every day, and a full one every week.
- Each storage server keeps a full copy, and any two of the three are enough to work.
- Backups are encrypted before they leave the database server.

## Plan the servers

The layout is databases at A, B and C, and backups at A, B and D. It needs four Linux servers.

| Server | Holds | Notes |
| :--- | :--- | :--- |
| A | Database and backups | The first leader. Put it where the busiest apps are |
| B | Database and backups | Best close to A, since every commit waits for the nearest standby |
| C | Database | Leads only when A and B can't, if listed in `LAST_RESORT` |
| D | Backups | Needs no apps and no database |

Each server needs:

- **Linux on an x86-64 processor, with Docker or Podman.** The package isn't built for ARM.
- **A fixed IP address** that the other servers can reach. Use addresses in the config file, not names.
- **A synchronized clock** (NTP). A site whose clock is off by 15 seconds or more can be reported as not working.
- **Disk space.** For the database: its own size, about 15 GB of room for waiting changes, and as much again as the database if you want to restore copies there. For backups: roughly three to four compressed full copies plus the daily changes, at *each* storage server. That is an estimate, not a measurement. Put the backups on their own disk, so that they can't fill the database's.

### Open these ports

| Port | Used by | Open to |
| ---: | :--- | :--- |
| 5432 | Postgres | All four servers, and the apps |
| 6432 | The connection pool, if it's on | All four servers, and the apps |
| 2379, 2380 | etcd | All four servers |
| 8008 | Patroni | All four servers |
| 3900, 3901 | Backup storage | All four servers |

Everything on these ports is encrypted and needs a key or a password. Still, let the firewall block all but the above.

`ALLOW` in the config file is a second check, by Postgres itself. It takes one or more address ranges with spaces between them, and every database server and app must be in one of them.

## Set it up

### 1. Install the package at each server

Each server needs Docker or Podman, but no internet access:

```bash
sudo apt install docker.io   # Ubuntu
sudo dnf install podman      # Red Hat 9 and 10
```

Download `pg-anywhere-<version>-linux-amd64.tar.gz` from the [releases](https://github.com/derekleeth/pg-anywhere/releases), copy it to all four servers, and at each one:

```bash
tar xzf pg-anywhere-<version>-linux-amd64.tar.gz
cd pg-anywhere-<version>-linux-amd64
sudo ./install.sh
```

This loads the package, checks that each of its programs can run there, and adds the command `pgha`. It doesn't start anything. To build the package yourself, use [`build.sh`](../prototypes/patroni/release/build.sh).

### 2. Make the keys, once

```bash
sudo pgha key
```

This prints a `CLUSTER_KEY`, which protects the connections between the sites, and a `BACKUP_KEY`, which encrypts the backups.

> **Keep a copy of both keys away from these servers, such as in a password manager.** Without `BACKUP_KEY`, no backup can ever be read. It also can't be changed later. Anyone who has the keys can take over the database.

### 3. Open the ports

Red Hat's firewall blocks [the ports](#open-these-ports) at first. This opens them to everyone, so limit it to the right addresses for real use:

```bash
sudo firewall-cmd --permanent --add-port={2379,2380,5432,6432,8008,3900,3901}/tcp && sudo firewall-cmd --reload
```

### 4. Write the config file at each server

`install.sh` has put an example at `/etc/pgha.conf`. Change it to this. **Only the `SITE` line differs between servers.** The addresses are examples.

```bash
SITE=a
SITES="a@10.1.0.10 b@10.2.0.10 c@10.3.0.10"
HOME=a
LAST_RESORT="c"
ALLOW="10.1.0.0/24 10.2.0.0/24 10.3.0.0/24"
CLUSTER_KEY=<from step 2>
BACKUP_KEY=<from step 2>
STORAGE="a@10.1.0.10 b@10.2.0.10 d@10.4.0.10"
BACKUP_KEEP_DAYS=14
BACKUP_AT=02:00
```

| Setting | Meaning |
| :--- | :--- |
| `SITES` | The three database sites |
| `HOME` | The site that creates the empty database the first time |
| `LAST_RESORT` | Sites that should lead only when no other can |
| `ALLOW` | The address ranges from which servers and apps may connect to Postgres. A single address works too |
| `STORAGE` | The three sites that keep the backups. A site that is also in `SITES` needs the same address in both |
| `BACKUP_AT` | When the daily backup starts, in UTC |
| `POOL` | `on` adds the [connection pool](#use-the-connection-pool). Not in the example above, so it's off |

Only root can read the file, since it holds the keys.

### 5. Check, then start each server

The same at every server, in any order:

```bash
sudo pgha check
sudo pgha start
```

`check` looks for a wrong config file, a clock that isn't synchronized and blocked ports, and says in a few short lines what is wrong. Before the start, every other server should show up as "can be reached".

The database is then in `/srv/pgha/db` and the backups are in `/srv/pgha/backups`, so mount your disks there before the start. After a reboot, the container starts by itself.

### 6. Check it

At any server:

```bash
sudo pgha status
```

After about a minute it should look like this:

```
site a (10.1.0.10): leader, backup storage, disk 12% full
site b (10.2.0.10): standby, up to date, backup storage, disk 12% full
site c (10.3.0.10): standby, up to date, disk 9% full
site d (10.4.0.10): backup storage, disk 4% full
alerts: off; set ALERT_SLACK or ALERT_EMAIL to turn them on
backups: can restore 2026-12-30 14:45:20 to 2026-12-30 14:45:21 UTC, last backup 2026-12-30 14:45:20
all good
```

Until then it lists what isn't ready yet, such as storage that "is new and is being filled".

### 7. Turn on alerts

The sites watch each other, and one of them sends a message to Slack, to email or to both when something needs attention. Add these lines to `/etc/pgha.conf`, the same at every server, and leave out what you don't use:

```bash
ALERT_NAME="orders database"
ALERT_SLACK=https://hooks.slack.com/services/...
ALERT_EMAIL="oncall@example.com team@example.com"
ALERT_FROM=pgha@example.com
ALERT_SMTP=smtp.example.com:587
ALERT_SMTP_USER=pgha
ALERT_SMTP_PASSWORD=<password>
```

| Setting | Meaning |
| :--- | :--- |
| `ALERT_NAME` | What the messages call this database, which helps when you have several |
| `ALERT_SLACK` | The address of an [incoming webhook](https://docs.slack.dev/messaging/sending-messages-using-incoming-webhooks/) for one channel. Create a Slack app, turn on incoming webhooks, and add one for the channel. Whoever has the address can post there, so treat it like a password |
| `ALERT_EMAIL`, `ALERT_FROM` | Who gets the emails, and the sender. Without `ALERT_FROM`, the first address is also the sender |
| `ALERT_SMTP` | Your mail server and its port, 587 or 465. An internal server that takes mail without encryption on port 25 works too |
| `ALERT_SMTP_USER`, `ALERT_SMTP_PASSWORD` | Only if the mail server wants a login. The password is only sent encrypted, and only to a server with a valid certificate |
| `ALERT_SMTP_CA` | Only if that certificate is from your own authority: the path of its certificate inside the container |

**Every server must be able to reach Slack (`hooks.slack.com`, port 443) or the mail server**, since any of them may have to send the alert.

If the servers run already, restart them [one at a time](#restart-or-reboot-a-server). Then send a test message from each one:

```bash
sudo pgha test-alert
```

### 8. Create a database for an app

Only at the leader. The standbys copy it.

```bash
sudo pgha psql
```

```sql
CREATE ROLE app LOGIN PASSWORD 'a long random password';
CREATE DATABASE app OWNER app;
```

## Connect an app

There are two ways: directly, or through the [connection pool](#use-the-connection-pool). Directly, the app lists all three servers, the one at its own site first, and its driver picks the one that accepts writes.

First save the certificate with which apps check that they reach the right servers. Run this at any database server, and give the file to the apps. It isn't secret.

```bash
sudo pgha ca > ca.crt
```

SQLAlchemy with psycopg:

```python
engine = create_engine(
    "postgresql+psycopg://app:PASSWORD@/app"
    "?host=10.1.0.10:5432&host=10.2.0.10:5432&host=10.3.0.10:5432"
    "&target_session_attrs=read-write&connect_timeout=2&tcp_user_timeout=5000"
    "&keepalives_idle=5&keepalives_interval=2&keepalives_count=3"
    "&sslmode=verify-full&sslrootcert=/path/to/ca.crt",
    pool_pre_ping=True,
    pool_timeout=5,
)
```

These are the settings from the [app test](app-test-results.md#settings-an-app-needs), plus the certificate check. [`db.py`](../prototypes/patroni/app/db.py) has them for asyncpg and async psycopg too.

What the unusual parts do:

- **`target_session_attrs=read-write`** skips the standbys and finds the leader.
- **`tcp_user_timeout=5000`** and the **`keepalives`** give up on a server that is dead or cut off. Without them, an app can hang long after a new leader is ready.
- **`pool_pre_ping=True`** drops dead connections before they are used, and **`pool_timeout=5`** keeps requests from waiting long for a free one.

Two more things to set:

- **Async apps** also need a time limit around each request's database work, such as `asyncio.timeout(10)`. asyncpg doesn't know the settings above and needs its own.
- **Keep the number of connections below the limit.** Each server allows 100 by default ([how to change it](#change-a-postgres-setting)). Pool size plus overflow, times the number of app processes, should stay well below that. SQLAlchemy's default is up to 15 per process.

Apps must be ready to run a failed transaction again. If the connection breaks during `COMMIT`, the app can't know whether the write was saved, and a retry can save it twice. Give each request a unique key that is saved with it. **Finding that key afterwards isn't proof that the write is safe:** the app must write to that row and commit before it confirms. [Example](app-test-results.md#retries-can-confirm-something-that-gets-lost).

### Use the connection pool

For apps that run into "too many clients". It is off unless the config file has this line, at every site:

```bash
POOL=on
```

Then restart the sites one at a time, [the leader last](#restart-or-reboot-a-server). Each database site now also listens on port 6432. Many app connections share a few database connections there, and it finds the leader itself.

An app needs three changes in its connection string:

```python
engine = create_engine(
    "postgresql+psycopg://app:PASSWORD@/app"
    "?host=10.1.0.10:6432&host=10.2.0.10:6432&host=10.3.0.10:6432"  # port 6432, the nearest server first
    "&connect_timeout=2&tcp_user_timeout=5000"                      # without target_session_attrs
    "&sslmode=verify-full&sslrootcert=/path/to/ca.crt",
    pool_pre_ping=True,
)
```

> **Leave out `target_session_attrs`.** The pool can keep calling itself read-only after a failover, and an app that asks for a server that accepts writes then finds none. In the tests, that turned a pause of 21 seconds into 54.

To let the standbys answer some of the reads, add a second engine and use it only for those:

```python
readonly_engine = engine.execution_options(postgresql_readonly=True)
```

Everything else goes to the leader, also single `SELECT`s. A standby is usually a moment behind, and up to 30 seconds while a long read runs on it, so don't use the second engine to look at something that was just saved, or to find out whether a write succeeded.

Good to know:

- **Logins** are the normal Postgres roles and passwords. The pool serves a role for each database that it owns, or that was granted to it by name with `GRANT CONNECT ON DATABASE … TO …`. A new or changed one works after about 5 seconds.
- **Its size** follows from `max_connections`: all but 25, divided by three sites and by the number of app logins. `pgha status` shows the result. When apps wait in vain for a connection, it says so.
- **It closes at a site that can't reach the leader** while another site can, so that apps go there. List all three servers in every app. If a database server is cut off from both other sites, its pool stays open for reads, and apps that list it first can't write.
- **`LISTEN`/`NOTIFY` needs port 5432.** The pool doesn't pass on notifications.
- **An app that runs on a database server itself must use port 6432** when the pool is on. Port 5432 accepts only the bundle's own connections from there.

[How it was tested](connection-pool.md)

### Migrations

Alembic migrations use the same address and run once. They reach the standbys like any other change. If several app instances migrate when they start, they need a lock, and [the usual one can deadlock](app-test-results.md#migrations). [`env.py`](../prototypes/patroni/app/migrations/env.py) has one that doesn't. Start each migration that has `CREATE INDEX CONCURRENTLY` with `DROP INDEX CONCURRENTLY IF EXISTS`, so that it can run again after a failure.

## Look after it

### Every day: is it healthy?

```bash
sudo pgha status
```

It works at any server and names the site and the part at fault. With [alerts](#7-turn-on-alerts) on, you don't have to look, because a message comes when:

- `pgha status` has reported the same problem for a minute. That covers sites, their parts, links between sites, full disks, backups and the backup storage.
- another site has become the leader, or Patroni froze at a site and the bundle dealt with it
- a problem is solved. This one waits two minutes, in case it comes back.
- a problem is still open a day later

One site sends each message, and another takes over if it can't. Expect the message about a dead site one to three minutes after it died. A site that is cut off from the others, but not from Slack or the mail server, also sends a message of its own, because it can't know whether the others still work.

Every hour, each site checks that it can still reach Slack and the mail server. If not, `pgha status` says so, and a message goes out the other way if you have set up both.

**If nothing can send, nobody is told**, such as when all sites are down or the only mail server is. An existing monitoring system can cover that: let it run `pgha status`, which ends with exit code 0 when all is good and 1 when there is a problem.

For details, every part writes to one log:

```bash
sudo pgha logs --since 1h
```

### Move the leader

```bash
sudo pgha switch b
```

Writes pause for about 3 to 4 seconds, and open transactions fail. Use this before maintenance at the leader, or to bring the leader home after a failure.

### Restart or reboot a server

One server at a time:

1. If it is the leader, move the leader away first.
2. Reboot, or run `sudo pgha restart`.
3. Wait until `pgha status` says "all good" before you go on to the next server.

Never stop two database sites at once, since writes stop then.

### Install a newer version

**Never tried with a version that really differs.** Going from one package to another with the same contents worked. Install it at one server after the other, in the order D, C, B, and A last, after moving the leader to B. The data stays on the disk. At each one, unpack the new package, and then:

```bash
sudo ./install.sh    # changes nothing yet
sudo pgha start      # switches to the new version
```

Wait for "all good" before the next server. Try a new version on test servers first. A new major version, such as PostgreSQL 19, needs work on the bundle itself.

### Change a Postgres setting

Postgres starts with 256 MB of `shared_buffers` and 100 connections, which is small for a real server. A common starting point for `shared_buffers` is a quarter of the server's memory. Run at any database server:

```bash
sudo pgha patronictl edit-config --force -s postgresql.parameters.shared_buffers=8GB -s postgresql.parameters.max_connections=200
```

This applies to all three sites. Some settings, like these two, also need a restart of Postgres. Do the standbys first and the leader last, and wait for "all good" in between:

```bash
sudo pgha patronictl restart main c --force
```

### Change the config file

Edit it at every server, then restart them one at a time as above. Not everything can be changed:

| Setting | Can it be changed later? |
| :--- | :--- |
| `ALLOW`, the `ALERT` lines | Yes. While the `ALERT` lines differ between servers, `pgha status` says so |
| `POOL` | Yes |
| `LAST_RESORT`, `BACKUP_KEEP_DAYS`, `BACKUP_AT` | It should work the same way, but wasn't tested |
| `CLUSTER_KEY` | Only by stopping all sites |
| `BACKUP_KEY`, the names in `STORAGE` | No |
| Addresses, or adding a site | Not tested |

## When something breaks

Start with `sudo pgha status` at any working server.

| What happened | What the bundle does | What you do |
| :--- | :--- | :--- |
| The leader's server or site is down | Another site leads after about 20 to 30 seconds | Repair it. Then move the leader home if you like |
| A standby is down | Writes go on with the other one. **One more loss stops writes** | Repair it soon |
| One part stopped or froze | Restarts it if it stopped. If Patroni freezes at the leader, it is [replaced, or Postgres is stopped](patroni-guard.md) before another site leads. Any other frozen part is only reported | If it stays frozen, `sudo pgha restart` at that server |
| A server is gone for good | Goes on without it | [Replace it](#replace-a-dead-server) |
| The link between two sites is cut | Usually nothing changes, but apps that can't reach the leader can't write | Repair the link, or move the leader to a site that all can reach |
| One storage site is down | Backups and restores go on | Repair it. It catches up by itself |
| Two storage sites are down | The database goes on, and backups wait | Repair one soon. After 8 GB of waiting changes, the oldest are dropped, and some moments can't be restored |
| Two database sites are down | Writes stop. Nothing confirmed is lost if they come back | Bring one back. If both are gone for good, **don't just start two empty replacements**. Follow [these steps](#if-two-database-servers-are-gone-for-good) |
| Everything is gone except two storage sites | | [Rebuild from the backups](#rebuild-after-losing-every-database) |
| Someone deleted or changed the wrong rows | Copies the mistake to all sites | [Bring back the rows](#bring-back-lost-rows) |
| A disk is full | Reports it at 95%, or 90% for backup storage | Make room. Never delete files inside `/srv/pgha` by hand |

### Replace a dead server

Set up an empty server with the **same address and the same config file** as the dead one: install Docker or Podman, then do steps 1 and 3 to 5 of [Set it up](#set-it-up). There is nothing to do at the other servers.

It copies the database and the backups by itself. With small test databases, that took about a minute; it takes longer with more data. Make sure that the old server can't come back with the same address.

This works for one database server at a time.

### If two database servers are gone for good

Two empty replacements can't join the surviving server by themselves. When that was tried, nothing was lost, but the database stayed down. These steps worked, **once, on simulated servers**. The example has C as the survivor.

1. Make sure that the two dead servers can't come back.
2. At C, stop the bundle and save a copy of its database:

   ```bash
   sudo pgha stop && sudo docker rm pgha     # with Podman: sudo podman rm pgha
   sudo cp -a /srv/pgha/db /srv/pgha/db-saved
   ```

3. Still at C, make it forget the old group of three. The database itself stays:

   ```bash
   sudo rm -r /srv/pgha/db/etcd /srv/pgha/db/generation
   ```

4. Set `HOME=c` in the config file at every site. **This matters:** the home site is the one whose database the others copy.
5. Start C with the command from step 5 of [Set it up](#set-it-up), then set up the two new servers (steps 1 and 3 to 5).
6. Check with `pgha status`, and look at the newest rows.

If C was a standby, it can lack the very last writes that only the two lost servers had. The design protects against losing one site, not two.

## Restore from backups

A restore never touches the live database at first. It makes a **separate copy** next to it, which you can look at before you decide.

### Bring back lost rows

At the leader, with a moment just before the mistake. Times are in UTC:

```bash
sudo pgha copy "2026-12-31 14:05:00"
```

The copy runs on port 5433 of that server. Look at it:

```bash
sudo pgha psql -p 5433 -d app
```

Then bring over what is missing. This example copies rows of one table back into the live database:

```bash
sudo pgha psql -p 5433 -d app -c "COPY (SELECT * FROM orders WHERE id <= 300) TO STDOUT" |
  sudo pgha psql -d app -c "COPY orders FROM STDIN"
```

Remove the copy when you are done, since it takes as much disk space as the database:

```bash
sudo pgha drop-copy
```

`pgha backups` lists the backups and the moments that can be restored.

### Put the whole database back

If the entire database should return to an earlier moment, make a copy as above, check it, and then:

```bash
sudo pgha use-copy --yes
```

**This replaces the database at every site and disconnects all apps.** Changes made since that moment are then only in the backups, and `pgha` prints the command with which you can still look at them.

### Rebuild after losing every database

At least two storage servers and the config file with `BACKUP_KEY` must have survived.

1. Set up new, empty database servers with the same config file (steps 1 and 3 to 5). Leave the surviving storage in place.
2. `pgha status` says "BACKUP_TO holds the backups of another database". That is expected.
3. At site A, run `sudo pgha copy latest`, look at the copy, and then run `sudo pgha use-copy --yes`.

In the test, all three sites were whole again about two minutes after the loss, with a small database.

**Practice this.** Restore a copy once a month and look at it. A backup that nobody has restored is only a hope.

## Before real use

**Still to be built or tested:**

- [ ] Alerts through your real Slack and mail server. They are built, but were only tested with stand-ins
- [ ] One of the real apps going through leader failures. A [test app](app-test-results.md) has
- [ ] A trial on real servers with test data, including a real power cut
- [ ] Installing a newer version, including Garage
- [ ] Recovering from the loss of two database sites with one command instead of six steps
- [ ] Changing `CLUSTER_KEY` without stopping all sites

**To be decided:**

- [ ] Which servers to use
- [ ] Which Slack channel and mail addresses get the alerts, and who acts on them
- [ ] Who keeps the copy of the keys

## How the commands were checked

On 2026-12-30, the commands above ran on four simulated servers, each with its own address, one config file and empty directories. The database, the storage and the first backup were ready 57 seconds after the start. An app connected with the SQLAlchemy settings above, 300 deleted rows came back from a copy, every container was replaced one after the other, and an emptied site B was whole again after 46 seconds. After all three databases were deleted, everything was back from the backups in 80 seconds. After two were deleted, the third one kept every row and the others copied it.

What differed from this guide:

- The servers were containers with a network of their own in place of `--network host`. With `--network host`, only a start was tried.
- There was no `pgha` command on the server itself yet, so the same commands were typed as `docker exec pgha pgha …`.
- The package couldn't be built there from its Dockerfile, so a stand-in with the same Patroni, etcd, Garage and Caddy versions was used, but with PostgreSQL 18.7 and pgBackRest 2.58.0 from Ubuntu. The [release test](../prototypes/patroni/release/test-vms.sh) has since installed the real package on four simulated servers with Ubuntu and Rocky Linux.
- The machine had no IPv6. Garage crashed there at first, which is fixed: the bundle uses only IPv4 now.

The alerts were tested the same day in the same way, with stand-ins for Slack and for a mail server that insists on encryption and a login. In 10 kinds of failure, one message per channel came when it began and one when it was over, except where new trouble was added or a cut-off site also spoke for itself. The first message came 77 to 105 seconds after the failure. It also arrived when only site D was left, when the site that sends was frozen, and when that site couldn't reach Slack or the mail server. [What arrived](../prototypes/patroni/results/alerts). Nothing has been sent through the real Slack or a real mail server yet.

The numbers behind this guide: [failover](patroni-results.md), [encryption and backups](patroni-security-and-backups.md), [backup storage](garage-backups.md).
