---
title: "Entry-point inventory"
status: accepted
tags:
  - "architecture"
  - "entry-points"
---

Every entry point is a shell command; the scripts of `bin/` and the lab stands run from a git worktree, `@install.sh` and `@.github/scripts/package.sh` from any directory, the workflows on GitHub Actions. `@bin/lib.sh` is sourced by merge.sh and ship.sh, never run.

## CLI
- `@bin/ship.sh` — reviews, tests and calls merge.sh. Exit 0 means the branch is on the target. Exit 6 asks the current session to correct the branch or resolve an open rebase and retry.
- `@bin/merge.sh` — CLI. The locked merge of the current branch into the target; arguments go to `wt merge` as flags.
- `@bin/polyship` — CLI. The per-machine command: `ship`, `merge`, `history`, `logs`, `config`, `check`, `--version`; turns `-o KEY=VALUE` into env and runs ship.sh or merge.sh of its own version directory (`.archcore/architecture/polyship-cli.spec.md`).
- @bin/logs.sh connects the ship and merge scripts to @bin/logs.pl, the internal recorder and reader. @lab/logs.sh exercises the public commands in isolated repositories.
- `@install.sh` — CLI. `curl … | sh` once per machine and again to update: downloads `polyship.tar.gz` of a release, verifies its sha256, unpacks it into a version directory and links `~/.local/bin/polyship`; writes nothing into a repository (`.archcore/architecture/polyship-release.spec.md`).
- `@.github/scripts/package.sh` — CLI. `package.sh vX.Y.Z <dir>`: the release assets `polyship.tar.gz` and `checksums.txt`.
- `@example/demo.sh` — CLI. Three scripted sessions ship at once into a throwaway repository under /tmp; no agent.
- `@lab/race.sh` — CLI. Randomized N-session merge race, `MODE=bare|lock|ship`; one JSON line per event to `OUT`.
- `@lab/summary.py` — CLI. Per-mode numbers from the race JSON lines (gzip read as is).
- `@lab/lock.sh` — CLI. Lock checks T1–T6 against a stub `wt`; a regression guard.
- `@lab/polyship-checks.sh` — checks P1–P9 exercise packaging, installation, CLI flags and history in a throwaway HOME.
- `@lab/ship-checks.sh` — checks S1–S17 exercise ship decisions, CLI adapters and permission failures with stubs.
- `@lab/agent-integration.sh` — manual CLI integration checks with real OpenCode, Claude Code or Codex in temporary repositories. A scripted caller verifies advice, commits fixes or finishes a rebase and retries. Also tests owner decisions and CLI selection.
- `@lab/recover.sh` — replays known failures on `main`, `master` and a custom `MERGE_TARGET`, including denied Git writes.
- `@lab/replay.sh` — CLI. `replay.sh <repo> <back-merge-sha>`: one real conflict through ship.sh with a reviewer. Built-ins return advice and a custom resolver may complete the rebase.
- `@lab/merge-race.sh` — CLI. Six fixed scenarios on a throwaway repository; the original acceptance stand.
- `@lab/merge-batch.sh` — CLI. A model of a Bors-style batch queue against the serial lock.
- `@lab/resolve.sh` — CLI. The lab's scripted agent: finishes an open rebase keeping both sides; names a commit a conflict left empty in `merge-dropped`.
- `@lab/swarm.sh` — concurrent paid sessions on related tasks (`@lab/swarm/tasks.tsv`). Select `SWARM_AGENT=claude` or `SWARM_AGENT=codex`. `@lab/swarm/eval.sh` checks the results against hidden tests.
- `@lab/kill-stress.sh` — CLI. One SIGKILL at a random moment of ship.sh, then the recovery its messages ask for; counts landed, lost and stuck sessions.
- `@lab/suite-time.sh` — CLI. An adopter's real suite timed alone and k at once.
- `@lab/sessions.py` — CLI. The owner's Claude Code transcripts: sessions open at once, owner latency, task rhythm (aggregates only).
- `@lab/pairs.py` — CLI. Commit pairs of a real history: chain, textual, clean, semantic dependency.
- `@lab/queue.py` — CLI. `check`: the lock against a single-server queue; `predict`: capacity for a suite time and task rhythm, with what-ifs.
- `@lab/xfit.py`, `@lab/pareto.py`, `@lab/compare.py` — CLI. Model inputs from a campaign; where its time and suite runs go; before/after with bootstrap intervals.

## Other
- `@.config/wt.toml` `[pre-merge]` — hook. Worktrunk runs `lab/recover.sh`, `REPS=5 lab/lock.sh`, `lab/ship-checks.sh`, `lab/polyship-checks.sh` and `lab/logs.sh` on every `bin/merge.sh` of this repository.
- `@.github/workflows/ci.yml` — CI. The same checks on macOS and Linux, on a push to `main`, a pull request, and before a release.
- `@.github/workflows/release.yml` — CI. A pushed `vX.Y.Z` tag: the tag check, `ci.yml`, then `package.sh` and the GitHub Release.
- `@bin/ship.sh` → `@bin/agents.sh` — selected CLI or external adapter for review and conflict advice. `wt hook pre-merge --yes` runs the adopter’s tests.