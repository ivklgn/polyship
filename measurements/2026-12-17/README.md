# Review verdicts and recovery diagnostics

We ran [lab/race.sh](../../lab/race.sh) on macOS 26.6.2 with Bash 3.2.57,
Git 2.50.1 and Worktrunk 0.85.1. Each mode used seeds 900–999 and ten sessions
per run. Four independent batches per mode ran concurrently on the same machine.
Use the results to check correctness. Timing includes contention between batches.

The [lock](lock.jsonl.gz) runs exercise the merge queue directly.
The [ship](ship.jsonl.gz) runs use the project's pre-merge hook with review off
and scripted conflict advice. Neither mode calls a real reviewer. For the review
protocol see [S20](../../lab/ship-checks.sh). For a rebase that also changes a new
test on the target see [R25](../../lab/recover.sh).

To repeat one batch from the repository root, choose `lock` or `ship` and a
starting seed of 900, 925, 950 or 975. Use a fresh output file for each batch.

```sh
out=$(mktemp)
MODE=ship SEED=900 RUNS=25 N=10 GATE=hook SUITE=0.1 THINK=0.2 WINDOW=1 \
  OUT="$out" lab/race.sh
python3 lab/summary.py "$out"
```

To check the [report](../REPORT.md) against the archived events, run

```sh
python3 lab/summary.py measurements/2026-12-17/*.jsonl.gz
```
