# Contributing

Work in a worktree of this repository and land with `bin/merge.sh`: its own `pre-merge` gate
(`.config/wt.toml`) runs `lab/recover.sh`, `lab/lock.sh`, `lab/ship-checks.sh`, `lab/polyship-checks.sh` and `lab/logs.sh`. A change to the merge flow also gets a run of
`lab/race.sh` (`RUNS=100 N=10`, modes `lock` and `ship`) and a line in [measurements/REPORT.md](measurements/REPORT.md);
a new failure shape gets a deterministic replay in `lab/recover.sh` before its fix. A release is a pushed `vMAJOR.MINOR.PATCH` tag on `main`, the next version after the last one, set after the change
landed: `.github/workflows/release.yml` runs the same checks on macOS and Linux and publishes `polyship.tar.gz` and
`checksums.txt`. A published tag is never moved; a fix is the next version. Adopters update by running `install.sh` again.

Needs bash, perl, git ≥ 2.40 (`bin/` uses `rev-parse --path-format`, 2.31, and `merge-tree --merge-base`, 2.40) and
`wt` ≥ 0.80 (`brew install worktrunk`, `wt config shell install`); once per repository `wt config approvals add --yes`.

## Layout

| path | what it holds |
|---|---|
| `bin/` | The `polyship` launcher, `ship.sh`, `merge.sh`, CLI adapters in `agents.sh`, shared functions in `lib.sh` and the run archive in `logs.sh` and `logs.pl`. Each project keeps its setup and tests in its own `.config/wt.toml`. |
| `lab/` | Regression checks, test fixtures and measurements. The pre-merge checks use stub agents. The manual experiments below can call real agents. |
| `measurements/` | `REPORT.md` and, per measurement day, the raw data it is computed from; `lab/summary.py` reads the race files as they are (gzip included) |
| `.config/wt.toml` | this repository's own pre-merge gate |

## Lab

| stand | what it shows | run |
|---|---|---|
| `lab/race.sh` | N sessions with random overlapping edits, flaky and semantic test failures, random SIGKILLs; modes `bare` (plain `wt merge`), `lock` (`merge.sh`), `ship` (`ship.sh` with a stub agent); invariants after every run. A smoke and a measurement: it finds new failure shapes, it does not guard against old ones | `RUNS=100 N=10 MODE=ship OUT=/tmp/r.jsonl lab/race.sh` |
| `lab/summary.py` | per-mode numbers from the JSON lines | `python3 lab/summary.py /tmp/r.jsonl` |
| `lab/lock.sh` | the lock's failure points with a stub `wt` (T1-T6: two holders, a kill at start, a reused pid, signals, takeover time, a daemon that inherits the lock); a regression guard | `REPS=50 lab/lock.sh` |
| `lab/recover.sh` | Replays known failures including interrupted merges and denied Git writes on `main`, `master` and a custom target. | `lab/recover.sh` |
| `lab/ship-checks.sh` | S1–S22 cover reviews, conflicting verdicts, adapter failures, verified skill calls, caller fixes, retries, conflicts, CLI selection, overrides and permission failures with stub agents. | `lab/ship-checks.sh` |
| `lab/kill-stress.sh` | one SIGKILL at a random moment of ship.sh, then the recovery its messages ask for, repeated (`REPS`); counts landed, lost and stuck sessions | `REPS=300 lab/kill-stress.sh` |
| `lab/polyship-checks.sh` | P1–P10 cover packaging, install, failed updates, rollback, argument validation and `config` in a temporary HOME. | `lab/polyship-checks.sh` |
| `lab/logs.sh` | Run history and archived output across worktrees. | `lab/logs.sh` |
| `lab/agent-integration.sh` | [Check real CLIs](#check-real-clis) with synthetic changes in temporary worktrees. | `lab/agent-integration.sh review opencode` |
| `lab/swarm.sh` | Paid experiment with concurrent sessions. Explicitly set `SWARM_AGENT` to `claude` or `codex`. | `SWARM_AGENT=NAME lab/swarm.sh` |
| `lab/replay.sh` | Replay a real conflict. Built-ins give advice, custom resolvers can finish the rebase for comparison. | `SHIP_AGENT=NAME lab/replay.sh <repo> <back-merge-sha>` |
| `lab/merge-race.sh` | six fixed scenarios (the original acceptance stand) | `lab/merge-race.sh` |
| `lab/merge-batch.sh` | model of a Bors-style batch queue against the serial lock | `N=8 SUITE_SLEEP=2 lab/merge-batch.sh` |

### Check real CLIs

Run these manually. They use your CLI profiles, can send the test project to a provider and can cost money.
The script limits `PATH` to the named CLIs, system tools, Worktrunk, Node and ripgrep. With multiple CLIs
the first is selected explicitly except in the three selection checks below.

```sh
lab/agent-integration.sh review opencode       # auto-select the only CLI
lab/agent-integration.sh review claude codex   # select Claude for a valid change
lab/agent-integration.sh fix codex             # fix a typo and commit
lab/agent-integration.sh conflict claude       # keep both changes and continue a rebase
lab/agent-integration.sh decision opencode     # leave incompatible choices to the owner

lab/agent-integration.sh ambiguous claude codex  # no selection, stop before review
lab/agent-integration.sh skip claude codex       # review off, clean merge
lab/agent-integration.sh late claude codex       # review off, caller resolves without a CLI
```

For `fix` and `conflict` the reviewer is real. A scripted caller checks exit 6 and the unchanged
worktree or open conflict, applies the known fixture change and repeats the same command.
It checks the second review, tested commit, merge parents and tree. The test does not measure
whether an unattended coding agent can make the correction with its own permissions.

The default launcher is this checkout's `bin/polyship`. Set `POLYSHIP_BIN="$(command -v polyship)"`
to test the installed version. The script prints a private temporary directory with the repository,
worktree, output and history. Each ship has a 150-second timeout. A blocked fix or conflict exits
nonzero even when `main` stayed safe. Inspect the worktree for partial edits before removing the lab.
