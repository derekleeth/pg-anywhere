# Benchmark plan

The question: what does it cost to never lose an acknowledged write, and how much of that cost is distance?

## Setup

Three stock Postgres nodes in Docker, one per simulated site, and a load generator beside the leader and at a remote site. `tc netem` delays everything that crosses between sites, half the round trip in each direction. Each run measures the round trip and stops if it isn't what was asked for. Details: [bench/README.md](../bench/README.md).

## Baseline (phase 0)

| Dimension | Values |
| :--- | :--- |
| Round trip | 10, 30, 70, 150 ms, the same between all sites |
| Replication | Asynchronous; quorum `ANY 1` |
| Client | Beside the leader; at a remote site |
| Load | 8 connections, as fast as they can, 30 seconds per case |

| Workload | What it does |
| :--- | :--- |
| `w1` | One autocommit `INSERT`: the least a write can cost |
| `tx1` | `BEGIN`, `INSERT`, `COMMIT`: one write as SQLAlchemy sends it |
| `tx5`, `tx20` | 5 and 20 statements, each waiting for the previous answer |
| `mixed` | 80% reads, 20% writes, all on the leader: no read routing |
| `split` | The same operations with reads on the local standby, remote client only: what read routing could give. Reads and writes run side by side at full speed, so their ratio isn't fixed |

Reported for each case: p50, p95 and p99 latency from every transaction, throughput, failures, and replica lag.

## Rules

- Measured and calculated numbers are never mixed. Calculated ones are labeled.
- Raw output is committed with a description of the machine.
- Simulated results are used to compare cases with each other, not to predict production throughput.

## Known limits

- All nodes share one machine's CPU and disk. A real leader wouldn't compete with its standbys.
- Docker Desktop's virtual disk may confirm a flush faster or slower than a server's, which shifts all commits equally.
- Delay is constant. Real links have jitter and loss.
- Slow cases finish few transactions in 30 seconds, so their p99 is rough. The report shows the count.
- pgbench keeps connections open, so connection setup isn't included.

## Targets

To be proposed after the baseline, for `tx1` and `tx20` separately, at the round trips between the real sites.

## Later

- **Real servers:** repeat the baseline, then compare iroh, WireGuard and direct TLS.
- **Kill the leader under load** (phase 4): record every acknowledged write outside the cluster, kill the leader, measure the time until writes work again, and verify each recorded write. Repeat with partitions and frozen processes, not only clean kills. The pass mark is zero missing writes over many runs.
