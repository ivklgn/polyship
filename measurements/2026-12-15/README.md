# Caller fixes and retries

## Real CLI checks

Each cell lists the observed `polyship ship` exit codes in a completed scenario.
A scripted caller made the known correction between 6 and 0. The CLIs ran with their own model,
effort, credentials and permissions. Only the named reviewer was on the test PATH.

| Reviewer | Clean branch | Typo | Same-line edits | Incompatible defaults |
| --- | --- | --- | --- | --- |
| Claude Code 2.1.346 | 0 | 6 → 0 | 6 → 0 | 3 |
| Codex 0.177.4 | 0 | 6 → 0 | 6 → 0 | 3 |
| OpenCode 2.4.5 | 0 | 6 → 0 | 6 → 0 | 3 |

The [fixture](../../lab/agent-integration.sh) checks the branch and target before changing any file.
It then checks another review, the tested commit, both merge parents and the final tree.
The incompatible-default case asks the selected CLI about an open conflict with branch review off.
All three left the rebase open and the target unchanged.

With all three CLIs present, an unspecified reviewer returned 2. With review off and no selection,
a clean branch landed directly and a conflicting branch returned 6, then 0 after caller resolution.
Neither case started a reviewer. In a separate trial, a coding agent used the example instructions
and an explicit Claude reviewer, corrected `reed` to `red` and reran the same command. The tested tree landed.

These are small examples. The scenarios ran during development, including reruns. In an earlier
attempt OpenCode hit a free usage limit. Claude initially reported a future Git conflict as a code
defect, then put notes after its verdict. We clarified the review scope and required a final
plain-text verdict. An OpenCode check also had to be repeated after the test script changed on disk
during a run. No automatic provider switch or permission escalation was used.

Real CLI tests can incur charges. Run only the cases you need.

```sh
for reviewer in claude codex opencode; do
  for scenario in review fix conflict decision; do
    lab/agent-integration.sh "$scenario" "$reviewer"
  done
done
lab/agent-integration.sh ambiguous opencode claude codex
lab/agent-integration.sh skip codex opencode claude
lab/agent-integration.sh late claude codex opencode
```

## Parallel merge checks

macOS 26.6.2, Git 2.50.1, Bash 3.2.57, Worktrunk 0.80.0. Each mode covers seeds 500–599,
ten worktrees per seed. The lock mode calls `merge.sh` directly. In ship mode a stub sends
`CONFLICT FIX` and the session resolves the rebase outside the lock before trying again.
No real model runs in these checks.

The archived data combines four batches of 25 seeds per mode. The first six seeds in each ship
batch were rerun against the final scripts, replacing the runs that overlapped development.
The batches shared a machine, so use the data to check correctness. Timings include contention.

```sh
out=$(mktemp -d)
for mode in lock ship; do
  RUNS=100 N=10 MODE=$mode SEED=500 GATE=hook SUITE=0.1 WINDOW=1 THINK=0.2 \
    OUT="$out/$mode.jsonl" lab/race.sh
done
python3 lab/summary.py "$out"/{lock,ship}.jsonl
```

Read the [lock events](caller-lock.jsonl.gz) and [ship events](caller-ship.jsonl.gz) from the repository root.

```sh
python3 lab/summary.py measurements/2026-12-15/caller-*.jsonl.gz
```

## Review and logging fixes

The [lock](reliability-lock.jsonl.gz) and [ship](reliability-ship.jsonl.gz) runs used
Debian 13 on arm64, Git 2.47.3, Bash 5.2.37 and Worktrunk 0.80.0. To repeat them, use
the commands above with `SEED=800`. Both modes ran in four concurrent batches of 25
seeds each, starting at 800, 825, 850 and 875. The batches shared six CPUs.
The race exercises the merge flow. `lab/logs.sh` checks the archive separately.

```sh
python3 lab/summary.py measurements/2026-12-15/reliability-*.jsonl.gz
```

### Starting with a large history

On macOS, we compared `1c1f77c` and the working tree on an already merged branch.
We copied a failed `summary` result into 5,000 recent run directories with distinct IDs.
We timed `polyship ship -o review=off` once alone and then four times in parallel,
measuring wall time until all four finished. We repeated the experiment in a fresh
repository. Other tests were running on the same machine. The [raw timings](startup.tsv)
include a control with no seeded history. In that control, four concurrent starts
took 0.50–0.55 seconds before and 0.71–0.86 seconds after the change.

| Starts | Before, seconds | After, seconds |
| --- | --- | --- |
| One | 2.44, 2.83 | 0.43, 0.64 |
| Four together | 9.86, 8.79 | 0.71, 0.70 |

Startup still reads directory entries to reserve unique IDs. It skips decoding recent
summaries during automatic cleanup. Histories with full transcripts need size checks
and were outside this timing experiment.
