# pg-anywhere @VERSION@: test release

PostgreSQL 18 at three sites, with automatic failover and encrypted backups. **For tests only. Don't put real data in it.** The servers need no internet access. `deployment-guide.md` explains everything in more detail.

You need four Linux servers (x86-64) with fixed IP addresses, synchronized clocks, and Docker or Podman: `a`, `b` and `c` for the database, and `d` for backups only. The backups are kept at `a`, `b` and `d`. If Docker or Podman is missing:

```bash
sudo apt install docker.io   # Ubuntu
sudo dnf install podman      # Red Hat 9 and 10
```

The servers must reach each other on ports **2379, 2380, 5432, 8008, 3900 and 3901**, plus 6432 with the connection pool. Apps need 5432 (or 6432). Red Hat's firewall blocks them at first. This opens them:

```bash
sudo firewall-cmd --permanent --add-port={2379,2380,5432,6432,8008,3900,3901}/tcp && sudo firewall-cmd --reload
```

## 1. Install, on every server

Copy the downloaded file to each server, then:

```bash
tar xzf pg-anywhere-@VERSION@-linux-amd64.tar.gz
cd pg-anywhere-@VERSION@-linux-amd64
sudo ./install.sh
```

It checks that every program can run there, and starts nothing.

## 2. Make the keys, once, on one server

```bash
sudo pgha key
```

Keep a copy of both lines in a password manager.

## 3. Fill in the config file, on every server

```bash
sudo vi /etc/pgha.conf
```

Set the addresses in `SITES`, `STORAGE` and `ALLOW`, and paste the two keys. **The file is the same on every server except for the line `SITE=`.**

## 4. Check, then start, on every server

```bash
sudo pgha check
sudo pgha start
```

Before the start, `check` should say that every other server "can be reached". If it says "can't reach port", a firewall is in the way.

## 5. Look at the result, on any server

```bash
sudo pgha status
```

After a minute or two, the last line is `all good`.

## Try it

```bash
sudo pgha psql               # the database; it accepts writes at the leader
sudo pgha switch b           # move the leader; writes pause for a few seconds
sudo pgha copy latest        # at a, b or c: restore the backups into a separate copy, on port 5433
sudo pgha drop-copy
```

Then turn off the leader's server, watch `sudo pgha status` on another one, and turn it on again. For a minute or two, it can also say that the backups fail, until they go to another storage server.

## When something doesn't work

Run `sudo pgha check` on the server concerned. It prints a few short lines, and those that begin with `PROBLEM` say what is wrong. `sudo pgha logs --since 10m` has the details.

## Remove it

This deletes the database and the backups on that server:

```bash
sudo pgha stop
sudo docker rm pgha          # with Podman: sudo podman rm pgha
sudo rm -r /srv/pgha /etc/pgha.conf /usr/bin/pgha
```

[Licenses and source code](THIRD-PARTY.md)
