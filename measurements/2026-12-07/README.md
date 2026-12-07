# CLI agent adapters

Each archive contains the events from 100 runs of ten worktrees each. Both modes used seeds 500 through 599 on macOS 26.6.2 with Git 2.50.1, Bash 3.2 and Worktrunk 0.80.0. The two campaigns ran concurrently on the same machine, so their elapsed times include contention.

```sh
RUNS=100 N=10 SEED=500 MODE=lock OUT=/tmp/adapters-lock.jsonl lab/race.sh
RUNS=100 N=10 SEED=500 MODE=ship OUT=/tmp/adapters-ship.jsonl lab/race.sh
python3 lab/summary.py measurements/2026-12-07/*.jsonl.gz
```

The ship archive uses the repeat of seeds 500 through 503 on commit `624b269` after the final change to CRLF verdict parsing.

In ship mode the race harness disables review and uses its scripted agent to resolve conflicts. Separate live runs used OpenCode 2.4.5 with `opencode/deepseek-v4.1-flash-free` in disposable repositories. One reviewed and landed a documentation commit. The other resolved a conflict between two additions to the same list and landed both additions in alphabetical order.

The harness deliberately creates incompatible changes. For these seeds, each branch counted as `gave-up` had a semantic conflict with the accepted target. The harness verified the reason for each branch left out.
