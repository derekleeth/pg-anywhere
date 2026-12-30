# Simplicity test

[Goal 3](../README.md#goals-in-order) says that installing and running this must be simple. This test makes that pass or fail instead of a matter of taste. Every phase 1 prototype takes it, and phase 2 uses the results. [pg_replica](pg-replica-results.md#simplicity-test) has taken it and failed. The [Patroni bundle](patroni-results.md#simplicity-test) passed, also [with encryption and backups](patroni-security-and-backups.md#simplicity-test) and [with its own backup storage](garage-backups.md#simplicity-test). It still passes [with the connection pool](connection-pool.md#simplicity-test). [pgBattery](pgbattery-results.md#simplicity-test) passed three of the four checks.

**The rule: few parts, or parts bundled so well that they behave as one.** Many separate pieces are hard to set up, and harder to troubleshoot when something breaks at a bad moment.

## Pass marks

A prototype passes only if it meets all four. The numbers are a starting proposal, set before any prototype has been measured. Changing one later needs a written reason.

| Check | Passes when |
| :--- | :--- |
| Install | At most 5 steps per site, with one configuration file per site to edit by hand |
| Running parts | At most one service per site besides Postgres, or a [bundle](#what-counts-as-bundled) |
| Replace a dead site | At most 5 steps, all on the new server, while the other sites keep accepting writes |
| Troubleshoot | For every fault below, one command run at any working site names the site and the part at fault |

## How to count

- **Start** from clean servers with only the operating system and stock Postgres. **Finish** when an app can write and read at every site.
- **A step** is one command run, one file edited, or one value copied from one site to another.
- **A script counts as one step** only if it ships with the tool or is kept and tested in this repository. Commands joined on one line count separately.
- **A service** is anything that has to be running for the cluster to work, such as a failover manager, a consensus store, a proxy or a watchdog. Postgres and its extensions don't count.
- Write down each step while doing it. The list is committed with the result.

## What counts as bundled

Several parts count as one service only if the operator never has to handle them separately:

- one install and one upgrade, with versions that were tested together
- one configuration file
- one command to start and stop everything
- one status command that covers every part
- one place to read logs

If one of these is missing, each part counts. A bundle that is planned but not built doesn't count either.

## Faults for the troubleshooting check

Cause each one on its own, then run the status command at a site that still works.

1. Postgres is stopped at one site.
2. One helper part is stopped or frozen while Postgres keeps running. Repeat for each part.
3. The link between two sites is cut.
4. A standby falls far behind.
5. The disk is full at one site.
6. One site has a wrong password or an expired certificate.

For each fault, record what the command said, and how many other tools or logs were needed to find the cause. An answer such as "unhealthy", without the site and the part, is a fail.

## Using the result

- Test each prototype first as its parts ship, without a wrapper of our own. That shows what a bundle would have to hide.
- If it fails only because its parts are separate, list what a bundle would need. Phase 2 weighs that work against the other options.
- Phase 2 doesn't choose an option for real use until it passes. If the choice is to bundle or build, the result has to pass this test again.
- Passing doesn't make up for lost writes. Goal 1 still comes first.
