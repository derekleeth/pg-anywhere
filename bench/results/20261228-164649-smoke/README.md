# Benchmark 20261228-164649-smoke

Measured, not estimated. All sites are simulated on one machine, so throughput and disk speed say more about
that machine than about real servers. The machine is described in [environment.txt](environment.txt).

- **Client a** is beside the leader. **Client b** is at a remote site.
- **quorum** waits for one of two standbys (`ANY 1`). **async** doesn't wait.
- Lag is the highest seen on either standby, sampled twice a second.
- With fewer than about 1,000 transactions, p99 is only a few samples: read it as rough.

| Round trip | Mode | Client | Script | Transactions | p50 ms | p95 ms | p99 ms | Tx/s | Failed | Max lag ms |
| ---: | :--- | :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 30 ms | async | a | w1 | 43797 | 1.84 | 2.35 | 3.04 | 4379.7 | 0 | 33.0 |
| 30 ms | async | a | tx1 | 42743 | 1.90 | 2.40 | 3.10 | 4274.3 | 0 | 34.3 |
| 30 ms | async | b | w1 | 2454 | 31.41 | 32.05 | 32.98 | 245.4 | 0 | 58.6 |
| 30 ms | async | b | tx1 | 800 | 92.38 | 106.92 | 108.83 | 80.0 | 0 | 31.5 |
| 30 ms | quorum | a | w1 | 2441 | 32.59 | 33.58 | 34.73 | 244.1 | 0 | 62.1 |
| 30 ms | quorum | a | tx1 | 2416 | 32.86 | 33.91 | 35.25 | 241.6 | 0 | 32.8 |
| 30 ms | quorum | b | w1 | 1200 | 62.94 | 64.38 | 117.78 | 120.0 | 0 | 32.3 |
| 30 ms | quorum | b | tx1 | 608 | 125.58 | 138.87 | 216.00 | 60.8 | 0 | 37.7 |
