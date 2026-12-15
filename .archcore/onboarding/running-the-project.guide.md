---
title: "Running the project locally"
status: accepted
tags:
  - "onboarding"
---

Reader: a contributor changing the scripts or the lab; the reader runs every step. Source: `@CONTRIBUTING.md`.

## Prerequisites

- bash, perl, git ≥ 2.40 (`bin/`: `rev-parse --path-format` since 2.31, `merge-tree --merge-base` since 2.40), Worktrunk `wt` ≥ 0.80 (`brew install worktrunk`, `wt config shell install`)
- once per repository: `wt config approvals add --yes`

## Test

The gate uses stub agents and requires no CLI login. Run `@lab/agent-integration.sh` manually to check real clients in disposable repositories. It uses your CLI profiles. Like `@lab/swarm.sh` and `@lab/replay.sh`, it can incur provider charges.

```sh
lab/recover.sh
REPS=5 lab/lock.sh
lab/ship-checks.sh
lab/polyship-checks.sh
lab/logs.sh
```

## Measure a change to the merge flow

```sh
RUNS=100 N=10 MODE=lock OUT=/tmp/r.jsonl lab/race.sh
RUNS=100 N=10 MODE=ship OUT=/tmp/r.jsonl lab/race.sh
python3 lab/summary.py /tmp/r.jsonl
```

## Land

```sh
bin/merge.sh    # From the task worktree. This runs all the checks above.
```

## Release

The step actor is the maintainer, after the change landed on `main`.

1. Push `main` and wait for `.github/workflows/ci.yml` to pass on macOS and Linux.
2. Push the next version tag: `git tag vX.Y.Z main && git push origin vX.Y.Z`.
3. Wait for `.github/workflows/release.yml`: the tag check, the checks, then `polyship.tar.gz` and `checksums.txt`.
4. Install the release: `curl -fsSL https://raw.githubusercontent.com/ivklgn/polyship/main/install.sh | sh`.
5. Run `polyship --version` and `polyship check`.

A published tag is never moved; a fix ships as the next version. A tag that is not the next patch, minor or major version fails the tag check before anything is built.