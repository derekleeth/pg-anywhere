# Benchmark

Measures write latency across simulated sites, with asynchronous replication and with quorum commit. The reasoning is in the [benchmark plan](../docs/benchmark-plan.md).

Runs on Linux and macOS with Docker, and on Windows with Docker Desktop: use Git Bash. The Linux kernel under Docker needs `netem`; `doctor` checks this.

```bash
bench/bench.sh doctor           # check Docker and the delay simulation
bench/bench.sh smoke            # the smallest useful run, about 2 minutes after the first build
bench/bench.sh matrix --quick   # all round trips, two workloads, about 8 minutes
bench/bench.sh matrix           # the full plan, about 50 minutes
bench/bench.sh down             # remove the containers and their data
```

One set of your own:

```bash
bench/bench.sh run --rtt 70 --mode quorum --client b --workload tx20 --clients 4 --seconds 30
```

Four sites with a different round trip between each pair, in the order AB,AC,AD,BC,BD,CD. The leader is at A, and a third standby at site D and clients at C and D are added:

```bash
bench/bench.sh run --sites 14,30.5,71.2,31.9,57.6,64 --workload tx1,tx20
```

Run `bench/bench.sh down` before going back to `--rtt`.

`bench/bench.sh cancel` shows that a commit canceled while waiting for a standby is reported as successful ([why that matters](../docs/failure-modes.md#client-disconnects-or-cancels-during-commit)).

The first command creates `bench/.env` with random passwords. It is git-ignored. No port is published on your machine.

## Layout

```text
  site A 10.77.1.0/24      site B 10.77.2.0/24      site C 10.77.3.0/24
  pg-a (leader)            pg-b (standby)           pg-c (standby)
  client-a                 client-b
        \_______________________|_______________________/
                     wan 10.77.100.0/24
          every container delays what it sends by half the round trip
```

## Results

Each run makes a folder in `results/`:

| File | Holds |
| :--- | :--- |
| `README.md` | Table of the measurements |
| `results.csv` | The same with all columns |
| `environment.txt` | Machine, versions and Postgres settings |
| `site-rtts.txt` | With `--sites`: the measured round trip between each pair of sites |
| `raw/<case>/*.log.gz` | pgbench's log: every transaction's latency |
| `raw/<case>/*.txt`, `lag.csv` | pgbench's own summary, and replica lag samples |

To keep results, commit the folder. `environment.txt` names the processor, kernel and Docker version, but not the computer or user.

## Another Postgres version

Set `BASE_IMAGE` in `bench/.env`, for example `postgres:18`, then run `bench/bench.sh down` before the next run.
