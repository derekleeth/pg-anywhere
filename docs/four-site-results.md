# Four-site results

The [baseline](baseline-results.md) puts every site at the same distance. This run uses the distances between four real sites, named A to D here, with the leader at A. The delays are simulated on one laptop; the round trips come from pings between the sites, rounded. Measured on 2026-12-28. Raw results: [table](../bench/results/20261228-213137-sites/README.md), [CSV](../bench/results/20261228-213137-sites/results.csv), [environment](../bench/results/20261228-213137-sites/environment.txt), [every transaction](../bench/results/20261228-213137-sites/raw/).

Round trip in ms:

| | B | C | D |
| :--- | ---: | ---: | ---: |
| **A (leader)** | 14 | 30.5 | 71.2 |
| **B** | | 31.9 | 57.6 |
| **C** | | | 64 |

All sites run Postgres. Quorum commit waits for any one of the three standbys (`ANY 1`). Before the run, [every pair was measured](../bench/results/20261228-213137-sites/site-rtts.txt) from both sides.

All 46 cases finished with no failed transactions, and every write p50 is within 25% + 10 ms of the calculated value.

## Writes

p50 in ms. *Calculated* ignores server time.

| App at | Script | Async | Quorum | Cost of quorum | *Calculated, quorum* | p99, quorum | Transactions, quorum |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: |
| A | `w1` | 4.0 | 17.1 | +13.1 | *14.0* | 22.3 | 13,800 |
| A | `tx1` | 3.9 | 17.3 | +13.4 | *14.0* | 23.1 | 13,677 |
| A | `tx5` | 4.0 | 17.9 | +13.8 | *14.0* | 23.4 | 13,187 |
| A | `tx20` | 6.1 | 19.9 | +13.9 | *14.0* | 27.5 | 11,826 |
| B | `w1` | 16.0 | 30.6 | +14.6 | *28.0* | 34.0 | 7,764 |
| B | `tx1` | 43.8 | 59.3 | +15.6 | *56.0* | 125.8 | 3,851 |
| B | `tx5` | 102.4 | 122.2 | +19.7 | *112.0* | 220.3 | 1,704 |
| B | `tx20` | 319.4 | 335.1 | +15.7 | *322.0* | 657.7 | 692 |
| C | `w1` | 31.8 | 47.2 | +15.3 | *44.5* | 51.6 | 5,009 |
| C | `tx1` | 93.9 | 114.8 | +20.9 | *105.5* | 214.6 | 1,696 |
| C | `tx5` | 221.1 | 236.1 | +15.0 | *227.5* | 337.2 | 960 |
| C | `tx20` | 688.4 | 702.4 | +14.0 | *685.0* | 1,399 | 335 |
| D | `w1` | 72.8 | 96.4 | +23.6 | *85.2* | 210.1 | 2,018 |
| D | `tx1` | 217.6 | 233.4 | +15.8 | *227.6* | 362.8 | 937 |
| D | `tx5` | 505.8 | 526.9 | +21.0 | *512.4* | 1,026 | 424 |
| D | `tx20` | 1,585 | 1,601 | +16.5 | *1,580* | 3,234 | 143 |

- **Quorum commit costs the distance to the nearest standby, not the farthest.** That is B, 14 ms away, wherever the app is. The far sites don't slow commits down.
- **The app's distance to the leader costs more**, because every statement pays for it: 20 statements take 19.9 ms at A and 1,601 ms at D.
- *Calculated, not measured:* if B is down, the nearest standby is C, and a commit waits 30.5 ms instead of 14.

## Reads

p50 in ms, with quorum commit.

| App at | Read from the leader | Read from the local standby | Highest lag of any standby, `split` |
| :--- | ---: | ---: | ---: |
| B | 14.3 | 0.12 | 90.8 |
| C | 30.8 | 0.12 | 108.8 |
| D | 71.6 | 0.12 | 96.7 |

Local reads don't depend on distance, but can be stale by up to the lag.

## Limits

The [limits of the baseline](baseline-results.md#limits) apply here too: one laptop, constant delay, one run of 30 seconds per case, and a drive that stalls when commits are sparse. p99 is rough, most of all for the cases with fewer than 1,000 transactions. The slowest cases are also raised by each connection's first transaction.
