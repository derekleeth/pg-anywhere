**A test release. Don't put real data in it yet.** PostgreSQL 18 at three sites, with automatic failover and encrypted backups.

Download **`pg-anywhere-@VERSION@-linux-amd64.tar.gz`**. It is all you need for every server, and the servers need no internet access. They need Docker or Podman. The steps are in the [README](https://github.com/derekleeth/pg-anywhere/blob/v@VERSION@/prototypes/patroni/release/README.md), which is also in the package.

To check the download: `sha256sum -c pg-anywhere-@VERSION@-linux-amd64.tar.gz.sha256`

**Tested** by installing this file on four simulated servers without internet access: Ubuntu 22.04 and 24.04 with Docker, Rocky Linux 9 and 10 with Podman. Losing the leader, reboots, restoring a backup and switching to a package with a higher version number (but the same contents) all worked there.

**Not tested:** real servers, SELinux, Red Hat's firewall, a real power cut, and alerts through the real Slack or a real mail server.

The files that end in `-source` are the source code of the programs in the package, as their licenses ask. You don't need them.
