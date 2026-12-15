---
title: "Project stack"
status: accepted
tags:
  - "conventions"
  - "stack"
---

Use Bash compatible with 3.2 (the macOS default). Perl handles locks, file times and the run archive in `@bin/logs.pl`. `@lab/summary.py` uses Python 3.
Build on Worktrunk (`wt` ≥ 0.80, `@README.md`, 2026-10-22) and git ≥ 2.40 (`@bin/merge.sh`, `@bin/ship.sh`, `@bin/lib.sh` use `rev-parse --path-format` and `merge-tree --merge-base`; `@lab/replay.sh` needs 2.38); do not introduce another worktree or merge tool without an ADR.
The `pre-merge` hook in `@.config/wt.toml` and CI in `@.github/workflows/ci.yml` run `@lab/recover.sh`, `@lab/lock.sh`, `@lab/ship-checks.sh`, `@lab/polyship-checks.sh` and `@lab/logs.sh`. CI covers macOS and Linux.