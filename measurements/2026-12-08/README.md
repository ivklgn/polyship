# The gate runs once

Seeds 500 through 599, ten worktrees each, on macOS 26.6.2 with Git 2.50.1, Bash 3.2 and Worktrunk 0.80.0. `hook-before` and `quiet-before` ran the `bin/` of main (`BIN=<main checkout>/bin`), the others this branch's.

```sh
RUNS=100 N=10 SEED=500 MODE=lock OUT=/tmp/race-gate/lock.jsonl lab/race.sh
RUNS=100 N=10 SEED=500 MODE=ship OUT=/tmp/race-gate/ship.jsonl lab/race.sh
RUNS=100 N=10 SEED=500 MODE=ship GATE=hook OUT=/tmp/race-gate/hook-after.jsonl lab/race.sh
BIN=<main>/bin RUNS=100 N=10 SEED=500 MODE=ship GATE=hook OUT=/tmp/race-gate/hook-before.jsonl lab/race.sh
RUNS=40 N=10 SEED=900 MODE=ship GATE=hook OUT=/tmp/race-quiet/after.jsonl lab/race.sh
BIN=<main>/bin RUNS=40 N=10 SEED=900 MODE=ship GATE=hook OUT=/tmp/race-quiet/before.jsonl lab/race.sh
python3 lab/summary.py measurements/2026-12-08/*.jsonl.gz
```

`lock` ran next to `hook-after`, and `ship` next to `hook-before`, so the times of those four include contention and differ between the pair. The two `quiet` runs ran one after the other with nothing else on the machine; they are the pair to read times from.

`GATE=hook` makes ship.sh use the project's pre-merge hook as its gate, which is the only path where merge.sh can skip the hook. With ten sessions moving the target, most merges find it moved and run the hook again.
