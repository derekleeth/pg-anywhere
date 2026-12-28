# Baseline results

What the [benchmark plan](benchmark-plan.md) measured on one laptop on 2026-12-28. Raw results: [table](../bench/results/20261228-202332-matrix/README.md), [CSV](../bench/results/20261228-202332-matrix/results.csv), [environment](../bench/results/20261228-202332-matrix/environment.txt), [every transaction](../bench/results/20261228-202332-matrix/raw/).

All 88 cases finished, with no failed transactions. Numbers are measured p50 latency in ms unless marked *calculated*. Calculated values ignore server time.

## In short

- **Quorum commit costs about one round trip per transaction**, whatever the transaction's size.
- **Being remote costs one round trip per statement**, plus `BEGIN` and `COMMIT`. For 20 statements that far outweighs quorum commit.
- **Local reads take 0.1 to 0.2 ms instead of a full round trip**, but can be stale.
- p50 mostly follows the calculated model. p99 on this laptop is not a basis for decisions (see [limits](#limits)).

† The p50 is more than 25% + 10 ms above the calculated value. The likely cause is the drive, described under [surprises](#surprises), so don't read these as the cost of the design.

## Cost of quorum commit

Async → quorum (difference). The calculated difference is one round trip.

**Client beside the leader**

| Script | 10 ms | 30 ms | 70 ms | 150 ms |
| :--- | ---: | ---: | ---: | ---: |
| `w1` | 3.3 → 13.5 (+10.2) | 3.3 → 32.7 (+29.5) | 3.2 → 78.6 (+75.4) | 3.2 → 209.7 † (+206.4) |
| `tx1` | 3.4 → 13.8 (+10.3) | 3.3 → 33.0 (+29.8) | 3.2 → 118.4 † (+115.2) | 3.2 → 189.9 (+186.7) |
| `tx5` | 3.6 → 13.5 (+9.9) | 3.4 → 33.5 (+30.2) | 3.3 → 77.4 (+74.0) | 3.3 → 206.4 † (+203.1) |
| `tx20` | 6.1 → 17.1 (+11.1) | 7.6 → 35.7 (+28.1) | 5.2 → 81.3 (+76.0) | 5.1 → 195.8 (+190.6) |

**Remote client**

| Script | 10 ms | 30 ms | 70 ms | 150 ms |
| :--- | ---: | ---: | ---: | ---: |
| `w1` | 16.3 → 33.0 (+16.7) | 31.6 → 63.3 (+31.7) | 74.4 → 146.8 (+72.4) | 153.7 → 310.3 (+156.6) |
| `tx1` | 38.0 → 45.9 (+8.0) | 162.7 † → 134.6 (−28.0) | 220.4 → 289.6 (+69.2) | 454.8 → 609.8 (+155.0) |
| `tx5` | 83.4 → 125.8 † (+42.4) | 220.3 → 248.1 (+27.8) | 499.5 → 576.8 (+77.3) | 1,058 → 1,212 (+153.5) |
| `tx20` | 241.1 → 259.6 (+18.5) | 676.4 → 708.0 (+31.6) | 1,558 → 1,653 (+95.7) | 3,323 → 3,486 (+163.1) |

At 10 and 30 ms beside the leader, the difference is within about 2 ms of one round trip. At 70 and 150 ms it is up to 56 ms more. In those cases some commits waited much longer than others, which fits the drive stalls below.

The remote `tx1` difference at 30 ms is negative because its async case was disturbed (†), not because quorum is faster.

## Cost of being remote

Beside the leader → remote (difference).

| Script | Mode | 10 ms | 30 ms | 70 ms | 150 ms |
| :--- | :--- | ---: | ---: | ---: | ---: |
| `tx1` | async | 3.4 → 38.0 (+34.5) | 3.3 → 162.7 † (+159.4) | 3.2 → 220.4 (+217.2) | 3.2 → 454.8 (+451.6) |
| `tx1` | quorum | 13.8 → 45.9 (+32.2) | 33.0 → 134.6 (+101.6) | 118.4 † → 289.6 (+171.2) | 189.9 → 609.8 (+419.9) |
| `tx1` | *calculated* | *+30* | *+90* | *+210* | *+450* |
| `tx5` | async | 3.6 → 83.4 (+79.8) | 3.4 → 220.3 (+217.0) | 3.3 → 499.5 (+496.2) | 3.3 → 1,058 (+1,055) |
| `tx5` | quorum | 13.5 → 125.8 † (+112.3) | 33.5 → 248.1 (+214.5) | 77.4 → 576.8 (+499.5) | 206.4 † → 1,212 (+1,005) |
| `tx5` | *calculated* | *+70* | *+210* | *+490* | *+1,050* |
| `tx20` | async | 6.1 → 241.1 (+235.0) | 7.6 → 676.4 (+668.8) | 5.2 → 1,558 (+1,552) | 5.1 → 3,323 (+3,318) |
| `tx20` | quorum | 17.1 → 259.6 (+242.5) | 35.7 → 708.0 (+672.3) | 81.3 → 1,653 (+1,572) | 195.8 → 3,486 (+3,290) |
| `tx20` | *calculated* | *+220* | *+660* | *+1,540* | *+3,300* |

A remote app pays for every statement. Fewer statements per transaction, or a leader at the app's own site ([ADR 0005](decisions/0005-leader-placement.md)), saves more than avoiding quorum commit would.

## What local reads gain

Remote client. `mixed` sends everything to the leader; `split` reads from the local standby.

| Round trip | Mode | Read p50, `mixed` | Read p50, `split` | Write p50, `mixed` | Write p50, `split` | Highest lag, `split` |
| ---: | :--- | ---: | ---: | ---: | ---: | ---: |
| 10 ms | async | 10.34 | 0.16 | 33.5 | 32.6 | 22.2 |
| 10 ms | quorum | 10.25 | 0.12 | 45.2 | 45.3 | 38.5 |
| 30 ms | async | 30.33 | 0.12 | 93.8 | 94.6 | 122.7 |
| 30 ms | quorum | 30.32 | 0.12 | 125.4 | 125.7 | 79.1 |
| 70 ms | async | 70.36 | 0.12 | 214.9 | 215.0 | 185.4 |
| 70 ms | quorum | 70.38 | 0.12 | 324.9 | 313.2 | 173.0 |
| 150 ms | async | 150.45 | 0.12 | 456.3 | 454.9 | 343.3 |
| 150 ms | quorum | 150.44 | 0.12 | 609.9 | 609.0 | 264.3 |

- Reads no longer depend on distance. Writes gain nothing.
- Lag is the highest seen on either standby. A read from the standby can be that much behind, so an app may not see its own write.
- Don't compare the throughput of the two: in `split`, reads and writes run side by side at full speed, so their ratio isn't fixed.

## Replica lag and failures

- No transaction failed in any case.
- The highest lag was 1,140 ms (16 MB of WAL), in async `tx20` beside the leader at 150 ms.
- Quorum commit doesn't bound the lag of reads: its highest was 907 ms, in `tx20` beside the leader at 150 ms. It waits until a standby has the commit on disk, not until it is visible there.

## Surprises

- **The drive stalls when commits are sparse.** Flushing 8 kB repeatedly, outside Docker, took 0.6 ms (p50) without pauses, but 15.9 ms (p50) and 74 ms (p95) with 25 ms between flushes. This fits the pattern in the matrix: the busiest cases are steady and some slower ones are not. Why the drive does this wasn't investigated.
- **An earlier full run was set aside and isn't in the repository.** On the laptop's other drive, average write time rose from 0.075 ms to about 2.4 ms after about a minute of constant commits, and CI jobs overlapped the end. Docker's data was then moved to another drive and everything was run again. The [smoke run](../bench/results/20261228-164649-smoke/README.md) is from the first drive, so its local commits are faster (1.8 ms, against 3.3 ms here).
- **Slow cases show a p95 or p99 of about twice the p50.** That is each connection's first transaction, about twice as slow as the rest; pgbench prepares each statement on first use, which would add a round trip per statement. With 8 connections and few transactions, those 8 decide the percentile. For remote `tx20` with quorum at 70 ms, p99 is 3,278 ms with them and 1,744 ms without.
- **The round-trip check needed a fix** before the first run: it included the time of an ARP lookup. Its limits are unchanged.

## Limits

- One laptop runs all sites, and shares its CPU and drive between the leader, both standbys and the clients.
- The delay is simulated and constant, the same between all sites, with no jitter or loss.
- Each case ran once, for 30 seconds, so there is no measure of variation between runs.
- A server drive would behave differently, mostly in p95 and p99.
- These p99 values rest on fewer than 1,000 transactions, so 10 or fewer samples. All are from the remote client:

| Round trip | Mode | Cases with fewer than 1,000 transactions (count) |
| ---: | :--- | :--- |
| 10 ms | async | `tx20` (961) |
| 10 ms | quorum | `tx20` (828) |
| 30 ms | async | `tx20` (337) |
| 30 ms | quorum | `tx5` (928), `tx20` (326), `mixed-write` (884) |
| 70 ms | async | `tx5` (456), `tx20` (144), `mixed-write` (466) |
| 70 ms | quorum | `tx1` (767), `tx5` (394), `tx20` (136), `mixed-write` (368), `split-write` (726) |
| 150 ms | async | `tx1` (496), `tx5` (208), `tx20` (63), `mixed-read` (847), `mixed-write` (200), `split-write` (478) |
| 150 ms | quorum | `w1` (683), `tx1` (364), `tx5` (184), `tx20` (64), `mixed-read` (734), `mixed-write` (184), `split-write` (362) |
