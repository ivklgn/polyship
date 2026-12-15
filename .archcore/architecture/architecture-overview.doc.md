---
title: "Architecture overview"
status: accepted
tags:
  - "architecture"
  - "architecture-overview"
---

Polyship uses Bash and Perl with Worktrunk (`wt merge` and hooks). The lab includes Python analysis scripts.

The launcher `@bin/polyship` runs `@bin/ship.sh` and `@bin/merge.sh`. They share `@bin/lib.sh`. Use `@bin/agents.sh` for the CLI adapters and `@bin/logs.sh` with `@bin/logs.pl` for run history.

`@install.sh` installs or updates one copy per machine. `@.github/` contains CI and the tag-driven release. `@example/` contains the runnable demo. `@lab/` holds checks and experiments, `@measurements/` holds reports and raw data, and `@.config/wt.toml` defines the pre-merge checks.

| Area | Type | Covers |
|---|---|---|
| Stack | rule | language, Worktrunk and git versions, stack-agnostic bin/, test runner |
| Running locally | guide | prerequisites / the gate / a race measurement / landing a change |
| Entry points | doc | the CLI scripts of bin/ and lab/, the hook-bound and subprocess entries |
| Configuration | doc | MERGE_* and SHIP_* names and purpose, the polyship -o arguments, the install inputs, the adopter's wt.toml hooks, lab inputs |
| Merge | spec | Locked merge, target tracking, exit codes and recovery |
| Ship | spec | Reviewer selection, CLI settings and permissions, test runs, merge rounds and exit codes |
| Run logs | spec | Local run history, optional transcripts and retention in `@.archcore/architecture/run-logs.spec.md` |