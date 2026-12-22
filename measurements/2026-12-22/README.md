# Required review skills

We ran [lab/race.sh](../../lab/race.sh) on macOS 26.6.2 with Bash 3.2.57,
Git 2.50.1 and Worktrunk 0.85.1. Each mode used seeds 1000–1099 with ten
sessions per run. Four batches per mode shared the same machine with other
checks. Timing includes contention.

The [lock](lock.jsonl.gz) runs exercise the merge queue directly. The
[ship](ship.jsonl.gz) runs exercise the pre-merge hook and scripted conflict
advice with branch review disabled. These runs check the existing merge flow.
For skill verification, [S20–S22](../../lab/ship-checks.sh) cover compatibility,
CLI events and custom adapters. [R26](../../lab/recover.sh) replays a denied
skill followed by an approval on three target branches.

To reproduce a batch, choose `lock` or `ship` and a starting seed of 1000,
1025, 1050 or 1075. Use a fresh output file each time.

```sh
out=$(mktemp)
MODE=ship SEED=1000 RUNS=25 N=10 GATE=hook SUITE=0.1 THINK=0.2 WINDOW=1 \
  OUT="$out" lab/race.sh
python3 lab/summary.py "$out"
```

To recompute the [report](../REPORT.md) from the archived events, run

```sh
python3 lab/summary.py measurements/2026-12-22/*.jsonl.gz
```
