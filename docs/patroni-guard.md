# When Patroni freezes

**The [Patroni bundle](patroni-results.md) now stops the leader's Postgres when the Patroni that manages it freezes, before another site can take over.** If a new Patroni can take over the running Postgres first, apps notice nothing. The guard lost no confirmed write in 33 tests, and none of the short pauses or heavy loads made it stop a healthy database.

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

Measured on 2026-12-30 with three simulated sites on one cloud server, while apps wrote at two of them.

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

## Limits

- **Tested without backups and without distance between the sites.** The packages for pgBackRest couldn't be reached from the test machine, and its network can't simulate delays. Patroni was the same version, but from another package source. `pgha use-copy` with the guard wasn't tried.
- The server had 4 processors for up to three clusters at once, so the exact times will differ on real servers.
- On a busy server, a new Patroni can start too slowly to take over in time. Postgres is then stopped, for about 5 s. That happened once with the first version, which waited 1.5 s longer before asking.
- The guard can't stop a Postgres that hangs in the kernel, for example on a dead disk. It keeps trying. Only a hardware watchdog, which restarts the whole server, covers that.
- It uses the driver that Patroni has for its own tests, which writes to a pipe instead of a device. A new Patroni version could change it. No site would lead then, so `guard.sh once` belongs in the test of every upgrade.

## Run it yourself

With the [prototype](../prototypes/patroni/README.md) running: `bash guard.sh once`, and the other cases listed at the top of [`guard.sh`](../prototypes/patroni/guard.sh). The results above are in [`results/guard`](../prototypes/patroni/results/guard).
