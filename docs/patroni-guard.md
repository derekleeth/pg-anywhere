# When Patroni freezes

**The [Patroni bundle](patroni-results.md) now stops the leader's Postgres when the Patroni that manages it freezes, before another site can take over.** If a new Patroni can take over the running Postgres first, apps notice nothing. No confirmed write was lost in 33 tests with it on a cloud server and 27 on a laptop, and none of the short pauses or heavy loads made it stop a healthy database.

Before this, such a Postgres kept running next to the new leader. In the [app test](https://github.com/derekleeth/pg-anywhere/pull/27), that is where most of the lost orders came from.

## How it works

The guard is a small process inside the bundle. There is nothing to install or set, and no watchdog device is needed, so it works the same on a server and in a container.

Patroni renews its hold on the leader role every 5 seconds and then gives the guard a sign of life. Without a renewal, the other sites may elect a new leader after 20 seconds. These are the times with the default `TTL=20`; with another value they change with it.

| Silence | What the guard does | What apps notice |
| :--- | :--- | :--- |
| 6 s | Asks Patroni whether it still answers. If it doesn't within 2 s, the guard ends it and `pgha` starts a new one, which takes over the running Postgres | Nothing |
| 15 s | Stops Postgres at once, and Patroni too | No writes for about 5 s, until another site leads |

- **If the guard itself stops or freezes,** `pgha` starts a new one within about 10 s, and that one continues the count. Without a guard, Patroni refuses to lead.
- **If the whole server stood still and wakes up,** Patroni gets 2 s to act by itself first. See [below](#a-mistake-that-the-tests-found).
- **At a standby** it does nothing. A frozen Patroni there misleads nobody, and `pgha status` reports it.

`pgha status` shows for a day that it happened, but not as a problem, since it's over:

```
site a: Patroni froze at 2026-12-30 16:29:05 UTC and was started again; Postgres was stopped, so that another site could take over safely
```

## Results

### First tests

Measured on 2026-12-30 with three simulated sites on one cloud server, while apps wrote at two of them. Backups were off and there was no distance between the sites.

| Case | Runs | Postgres at the old leader | Longest time without writes | Lost |
| :--- | ---: | :--- | ---: | ---: |
| Patroni freezes once | 2 | Kept running | 0.2 s | 0 |
| Every new Patroni freezes too | 3 | Stopped 5.2 to 5.5 s before another site led | 5.5 to 5.8 s | 0 |
| The same, and `pgha` frozen | 2 | Stopped 5.1 and 5.5 s before | 5.4 and 5.9 s | 0 |
| The same, and the guard frozen | 1 | Stopped 5.0 s before | 5.3 s | 0 |
| Patroni frozen for 3 or 8 s | 2 | Kept running | 0.2 s | 0 |
| Whole server frozen for 10, 14 or 17 s | 3 | Kept running, same leader | As long as the freeze | 0 |
| Whole server frozen for 35 s | 1 | Stopped by its own Patroni after waking up | 36 s | 0 |
| Whole server wakes up during the election | 5 | Kept running once, otherwise stopped by its own Patroni | 19 to 27 s | 0 |
| 64 busy processes on the 4 processors | 1 | Kept running | 0.6 s | 0 |
| Patroni and Postgres both killed | 1 | Started again, same leader | 5.1 s | 0 |
| Server killed, frozen or cut off, or one link cut | 6 | As before | | 0 |

**The app that lost orders.** This is the version of the test app that only reads whether an order was saved, with Patroni frozen at the leader:

| | Runs | Confirmed orders lost |
| :--- | ---: | :--- |
| Without the guard | 3 | 1 in each |
| With the guard, Patroni freezes once | 3 | 0 |
| With the guard, every new Patroni freezes too | 3 | 0 |

Apps still have to [write before they confirm](https://github.com/derekleeth/pg-anywhere/pull/27). The guard doesn't cover a cut-off site, where the same mistake lost orders too.

### A mistake that the tests found

The first version lost 2 confirmed writes when the whole server had been frozen for 17 s and woke up just as the others were electing a leader. The candidates had already compared how much data they had. In the moment before the guard stopped it, the old leader confirmed two more writes. Its Patroni would have told the candidates that there still was a leader, but the guard had ended it too. So the guard now leaves a server that has just woken up to its own Patroni for 2 s. Five tests aimed at that moment then lost nothing.

*Not ruled out:* a gap of some milliseconds may remain in Patroni itself, if the old leader wakes up between the last answer to a candidate and that candidate's promotion.

### The whole bundle, with distances

The same evening on a laptop, with backups, the [connection pool](connection-pool.md) and the usual distances between the sites (14 to 71 ms round trip):

| Case | Runs | Postgres at the old leader | Longest time without writes | Lost |
| :--- | ---: | :--- | ---: | ---: |
| Patroni freezes once | 2 | Kept running | 0.3 s | 0 |
| Every new Patroni freezes too | 3 | Stopped 5.4 to 6.0 s before another site led | 6.0 to 11.7 s | 0 |
| The same, with apps on the connection pool | 1 | Stopped 6.1 s before | 10.5 s | 0 |
| The same, and `pgha` or the guard frozen | 2 | Stopped 5.5 and 6.0 s before | 6.1 and 6.5 s | 0 |
| Patroni frozen for 3 or 8 s | 2 | Kept running | 1.1 s | 0 |
| Whole server frozen for 10 or 17 s | 2 | Kept running, same leader | 11 and 18 s | 0 |
| Whole server frozen for 35 s | 1 | Stopped, not by the guard | 36 s | 0 |
| Whole server wakes up during the election | 4 | Stopped, not by the guard | 19 to 23 s | 0 |
| 64 busy processes, or Patroni and Postgres both killed | 2 | Kept running, or started again | 0.3 and 5.6 s | 0 |
| Server killed, site cut off, planned move | 3 | As before | | 0 |
| The app that only reads whether an order was saved, Patroni freezes once | 2 | Kept running | 0.5 s | 0 |
| The app with its safe retry: server killed (once through the pool), site cut off | 3 | As before | | 0 |

- **Restores and the guard don't disturb each other.** `pgha use-copy`, a copy of an earlier moment and the loss of all three sites passed with every row, and the guard did nothing.
- **Two pauses were about 5 s longer.** Once a standby asked the new leader for changes just before it was ready, and tried again only 5 s later. And the pool didn't serve requests that were already waiting when it found the new leader, so they ran into its 5 s limit.
- **After a dead server or site comes back,** `pgha status` can say for up to half a minute that the leader can't send changes to the storage.

## Limits

- The cloud server had 4 processors for up to three clusters at once, so the exact times will differ on real servers.
- On a busy server, a new Patroni can start too slowly to take over in time. Postgres is then stopped, for about 5 s. That happened once with the first version, which waited 1.5 s longer before asking.
- The guard can't stop a Postgres that hangs in the kernel, for example on a dead disk. It keeps trying. Only a hardware watchdog, which restarts the whole server, covers that.
- It uses the driver that Patroni has for its own tests, which writes to a pipe instead of a device. A new Patroni version could change it. No site would lead then, so `guard.sh once` belongs in the test of every upgrade.

## Run it yourself

With the [prototype](../prototypes/patroni/README.md) running: `bash guard.sh once`, and the other cases listed at the top of [`guard.sh`](../prototypes/patroni/guard.sh). The results of the first tests are in [`results/guard`](../prototypes/patroni/results/guard). Those from the laptop are in [`results`](../prototypes/patroni/results), from `201926` to `215551`.
