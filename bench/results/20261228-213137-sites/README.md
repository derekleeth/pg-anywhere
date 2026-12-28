# Benchmark 20261228-213137-sites

Measured, not estimated. All sites are simulated on one machine, so throughput and disk speed say more about
that machine than about real servers. The machine is described in [environment.txt](environment.txt).

- **Client a** is beside the leader. The others are at remote sites.
- Four sites, with round trips of 14,30.5,71.2,31.9,57.6,64 ms (AB, AC, AD, BC, BD, CD). The leader is at A.
- **Round trip** below is from the client's site to the leader. Measured pairs: [site-rtts.txt](site-rtts.txt).
- **quorum** waits for one of 3 standbys (`ANY 1`). **async** doesn't wait.
- Lag is the highest seen on any standby, sampled twice a second.
- With fewer than about 1,000 transactions, p99 is only a few samples: read it as rough.

| Round trip | Mode | Client | Script | Transactions | p50 ms | p95 ms | p99 ms | Tx/s | Failed | Max lag ms |
| ---: | :--- | :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 0 ms | async | a | w1 | 61459 | 3.96 | 5.10 | 6.14 | 2048.6 | 0 | 78.8 |
| 0 ms | async | a | tx1 | 61529 | 3.88 | 5.14 | 6.29 | 2051.0 | 0 | 78.6 |
| 0 ms | async | a | tx5 | 59407 | 4.05 | 5.24 | 6.73 | 1980.2 | 0 | 709.9 |
| 0 ms | async | a | tx20 | 38555 | 6.09 | 7.82 | 11.43 | 1285.2 | 0 | 428.7 |
| 0 ms | async | a | mixed-read | 230750 | 0.13 | 0.18 | 0.25 | 7691.7 | 0 | 419.1 |
| 0 ms | async | a | mixed-write | 57869 | 3.51 | 4.87 | 6.03 | 1929.0 | 0 | 419.1 |
| 14 ms | async | b | w1 | 14611 | 15.99 | 18.09 | 19.53 | 487.0 | 0 | 83.0 |
| 14 ms | async | b | tx1 | 5437 | 43.76 | 44.49 | 45.25 | 181.2 | 0 | 103.7 |
| 14 ms | async | b | tx5 | 2197 | 102.44 | 131.25 | 167.23 | 73.2 | 0 | 134.9 |
| 14 ms | async | b | tx20 | 720 | 319.37 | 388.87 | 640.51 | 24.0 | 0 | 280.2 |
| 14 ms | async | b | mixed-read | 9337 | 14.27 | 14.41 | 14.57 | 311.2 | 0 | 144.2 |
| 14 ms | async | b | mixed-write | 2340 | 43.80 | 44.66 | 97.70 | 78.0 | 0 | 144.2 |
| 14 ms | async | b | split-read | 1736131 | 0.13 | 0.17 | 0.25 | 57871.0 | 0 | 109.0 |
| 14 ms | async | b | split-write | 5418 | 43.76 | 44.56 | 46.53 | 180.6 | 0 | 109.0 |
| 30.5 ms | async | c | w1 | 7398 | 31.84 | 32.55 | 33.66 | 246.6 | 0 | 83.4 |
| 30.5 ms | async | c | tx1 | 2303 | 93.91 | 183.65 | 195.15 | 76.8 | 0 | 183.0 |
| 30.5 ms | async | c | tx5 | 971 | 221.11 | 315.65 | 381.89 | 32.4 | 0 | 218.0 |
| 30.5 ms | async | c | tx20 | 328 | 688.41 | 788.75 | 1404.78 | 10.9 | 0 | 385.4 |
| 30.5 ms | async | c | mixed-read | 4075 | 30.81 | 30.99 | 31.38 | 135.8 | 0 | 159.0 |
| 30.5 ms | async | c | mixed-write | 1080 | 93.58 | 151.88 | 191.14 | 36.0 | 0 | 159.0 |
| 30.5 ms | async | c | split-read | 1792398 | 0.12 | 0.16 | 0.24 | 59746.6 | 0 | 104.1 |
| 30.5 ms | async | c | split-write | 2467 | 93.51 | 116.15 | 146.43 | 82.2 | 0 | 104.1 |
| 71.2 ms | async | d | w1 | 3074 | 72.85 | 102.75 | 141.69 | 102.5 | 0 | 146.6 |
| 71.2 ms | async | d | tx1 | 1033 | 217.62 | 291.69 | 340.97 | 34.4 | 0 | 122.8 |
| 71.2 ms | async | d | tx5 | 440 | 505.82 | 606.18 | 1011.50 | 14.7 | 0 | 356.8 |
| 71.2 ms | async | d | tx20 | 144 | 1584.59 | 3168.43 | 3171.45 | 4.8 | 0 | 479.0 |
| 71.2 ms | async | d | mixed-read | 1864 | 71.56 | 71.85 | 72.27 | 62.1 | 0 | 299.0 |
| 71.2 ms | async | d | mixed-write | 431 | 216.54 | 282.08 | 435.34 | 14.4 | 0 | 299.0 |
| 71.2 ms | async | d | split-read | 1853327 | 0.12 | 0.15 | 0.22 | 61777.6 | 0 | 132.5 |
| 71.2 ms | async | d | split-write | 1037 | 217.43 | 285.41 | 335.29 | 34.6 | 0 | 132.5 |
| 0 ms | quorum | a | w1 | 13800 | 17.09 | 18.85 | 22.29 | 460.0 | 0 | 76.6 |
| 0 ms | quorum | a | tx1 | 13677 | 17.28 | 19.07 | 23.12 | 455.9 | 0 | 230.2 |
| 0 ms | quorum | a | tx5 | 13187 | 17.87 | 19.77 | 23.38 | 439.6 | 0 | 278.5 |
| 0 ms | quorum | a | tx20 | 11826 | 19.95 | 21.42 | 27.52 | 394.2 | 0 | 335.2 |
| 0 ms | quorum | a | mixed-read | 53143 | 0.13 | 0.19 | 0.26 | 1771.4 | 0 | 229.9 |
| 0 ms | quorum | a | mixed-write | 13193 | 17.33 | 19.05 | 23.08 | 439.8 | 0 | 229.9 |
| 14 ms | quorum | b | w1 | 7764 | 30.59 | 31.53 | 34.05 | 258.8 | 0 | 86.8 |
| 14 ms | quorum | b | tx1 | 3851 | 59.32 | 65.74 | 125.76 | 128.4 | 0 | 135.6 |
| 14 ms | quorum | b | tx5 | 1704 | 122.16 | 203.25 | 220.35 | 56.8 | 0 | 215.6 |
| 14 ms | quorum | b | tx20 | 692 | 335.06 | 393.05 | 657.74 | 23.1 | 0 | 175.5 |
| 14 ms | quorum | b | mixed-read | 8199 | 14.27 | 14.41 | 14.60 | 273.3 | 0 | 102.1 |
| 14 ms | quorum | b | mixed-write | 2027 | 59.11 | 60.32 | 89.92 | 67.6 | 0 | 102.1 |
| 14 ms | quorum | b | split-read | 1756641 | 0.12 | 0.17 | 0.25 | 58554.7 | 0 | 90.8 |
| 14 ms | quorum | b | split-write | 4014 | 59.18 | 60.38 | 63.92 | 133.8 | 0 | 90.8 |
| 30.5 ms | quorum | c | w1 | 5009 | 47.18 | 48.17 | 51.60 | 167.0 | 0 | 84.6 |
| 30.5 ms | quorum | c | tx1 | 1696 | 114.84 | 212.32 | 214.64 | 56.5 | 0 | 173.5 |
| 30.5 ms | quorum | c | tx5 | 960 | 236.13 | 281.23 | 337.18 | 32.0 | 0 | 176.1 |
| 30.5 ms | quorum | c | tx20 | 335 | 702.41 | 733.99 | 1398.64 | 11.2 | 0 | 301.8 |
| 30.5 ms | quorum | c | mixed-read | 3958 | 30.82 | 31.02 | 31.31 | 131.9 | 0 | 286.4 |
| 30.5 ms | quorum | c | mixed-write | 994 | 109.03 | 153.47 | 193.96 | 33.1 | 0 | 286.4 |
| 30.5 ms | quorum | c | split-read | 1833815 | 0.12 | 0.16 | 0.24 | 61127.2 | 0 | 108.8 |
| 30.5 ms | quorum | c | split-write | 1852 | 111.15 | 187.25 | 237.00 | 61.7 | 0 | 108.8 |
| 71.2 ms | quorum | d | w1 | 2018 | 96.40 | 167.57 | 210.08 | 67.3 | 0 | 113.8 |
| 71.2 ms | quorum | d | tx1 | 937 | 233.43 | 305.53 | 362.82 | 31.2 | 0 | 119.4 |
| 71.2 ms | quorum | d | tx5 | 424 | 526.85 | 643.39 | 1025.62 | 14.1 | 0 | 301.5 |
| 71.2 ms | quorum | d | tx20 | 143 | 1601.06 | 3179.74 | 3233.65 | 4.8 | 0 | 341.8 |
| 71.2 ms | quorum | d | mixed-read | 1732 | 71.57 | 71.80 | 72.68 | 57.7 | 0 | 311.1 |
| 71.2 ms | quorum | d | mixed-write | 426 | 232.81 | 338.70 | 449.49 | 14.2 | 0 | 311.1 |
| 71.2 ms | quorum | d | split-read | 1838541 | 0.12 | 0.15 | 0.22 | 61284.7 | 0 | 96.7 |
| 71.2 ms | quorum | d | split-write | 976 | 232.85 | 286.84 | 328.29 | 32.5 | 0 | 96.7 |
