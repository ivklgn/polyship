---
title: "Plan: the gate runs once on a commit it already passed, and the project decides when the review runs"
status: draft
tags:
  - "config"
  - "merge"
  - "ship"
---

## Goal

Two changes to `polyship ship`, found on 2026-12-04 in an adopter, lifecore-app, while its gate was made to run only what the branch's diff reaches (its `.config/checks.sh`, the one `[pre-merge]` command).

**1. The gate runs twice on the same commit.** `@bin/ship.sh` runs the adopter's `pre-merge` hook before the queue (the default `SHIP_TEST`), and `wt merge` in `@bin/merge.sh` runs it again under the lock. When the target did not move in between, the rebase under the lock changes nothing and the second run tests the commit the first one passed.

- Seen: both lifecore-app ships of 2026-12-04 ran the hook twice with the target unmoved (`ship-test.log` and `ship.log` each hold the 453-test run).
- The cost there: a server-only branch's gate takes 2 min 39 s (one run, load average 3), so the repeat adds that much, and it is spent while the branch holds the repository lock.
- Here: `lab/race.sh` `MODE=ship` counts 2.65 suite runs per landed branch (`@measurements/REPORT.md`, RUNS=100 N=10 SEED=500).
- The way around it today is `-o test=true` or a lighter command (`@README.md`, "A slow suite"): the gate then runs once, but under the lock, where a red branch holds the queue for the whole suite. This plan keeps the full gate outside the lock and drops the repeat.

The repeat stays when the commit is not the one tested: the target moved, the rebase before the tests conflicted, a rejected push merged again on top, `SHIP_TEST` was set to another command, or `polyship merge` ran without ship.

**2. The review runs on every change.** `SHIP_REVIEW` (`review=on|off`) is the only switch, typed by hand per run. A project cannot say "no agent review for a branch that changes only documents" the way it says which tests a diff needs. The form of that setting is the owner's choice and is not made here (Waiting on).

## Tasks

### Phase 1: The gate runs once on a commit it already passed

Built on 2026-12-08 otherwise than T1–T3 say, after a review by two models: no record file. ship.sh hands merge.sh the gate's commit in the environment (`MERGE_TESTED`), and merge.sh first calls `wt merge --no-hooks --no-commit --no-rebase`, which lands that commit as it is or refuses; a refused call is followed by the ordinary merge. The checks are S11–S14 in `lab/ship-checks.sh` and R23–R23f in `lab/recover.sh`.

1. [x] T1 Record the commit and the target in `<git-dir>/ship-tested` after the default gate passes

   - files: @bin/ship.sh @lab/ship-checks.sh @.archcore/architecture/ship-sh.spec.md
   - covers: none
   - done when: `lab/ship-checks.sh` prints `PASS S11` (the record holds HEAD and the target after a green hook; no record when `SHIP_TEST` is set, when the tests were skipped, or left from an earlier run)
   - proof: `PASS S11` twice and `PASS S12` four times in `lab/ship-checks.sh`; the record is `MERGE_TESTED`, the commit alone

2. [x] T2 Skip the pre-merge hook in merge.sh when the record names HEAD and the target

   - files: @bin/merge.sh @lab/ship-checks.sh @.archcore/architecture/merge-sh.spec.md
   - covers: none
   - done when: `lab/ship-checks.sh` prints `PASS S12` (a counting hook ran once, the branch landed, the merge commit's tree equals the tested commit's)
   - proof: `PASS S11 the gate ran once, for the target; the merge commit holds the tested tree`; `PASS R23` for `main`, `master`, `develop`

3. [x] T3 Run the gate under the lock whenever the commit or the target differs from the record

   - files: @bin/merge.sh @lab/recover.sh
   - covers: none
   - done when: `lab/recover.sh` prints `PASS R23` (the target moved after the tests; a record naming another commit; a rejected push merged again on top: the hook ran under the lock each time)
   - proof: `PASS R23b`–`R23f` for the three targets: another commit, a target not in the branch, a rejected push, a target that moves after merge.sh's check, an uncommitted change

4. [x] T4 Run the adopter's post-merge hook once when the pre-merge hook is skipped

   - files: @bin/merge.sh @lab/ship-checks.sh
   - covers: none
   - done when: `lab/ship-checks.sh` prints `PASS S13` (a `[post-merge]` command left its mark once in the target's worktree)
   - proof: `PASS S13` twice: once after a skipped hook, once after an ordinary merge

5. [ ] T5 Let race.sh ship with the hook as the test, run both modes, add the report line

   - files: @lab/race.sh @measurements/REPORT.md
   - covers: none
   - done when: `RUNS=100 N=10 MODE=ship lab/race.sh` with the hook as the test gives 0 violations in `python3 lab/summary.py`, and `MODE=lock` the same
   - proof: —

6. [x] T6 Say in the README, the diagram and the limits that the gate repeats only after a rebase

   - files: @README.md @docs/how-it-works.svg @docs/how-it-works.html @.archcore/architecture/known-limits.doc.md @.archcore/architecture/configuration.doc.md
   - covers: none
   - done when: `grep -c "runs before the queue and again under the lock" README.md` prints 0
   - proof: the grep prints 0 (2026-12-08)

### Phase 2: The project decides when the review runs

Covers: none; expand when Phase 1 is proven.

## Waiting on

- The form of the review setting: a command whose exit code decides, path patterns, or no change (owner: ivklgn).
- The release tag that carries Phase 1 to adopters, `changing-the-merge-flow` clause 5 (owner: ivklgn).
- lifecore-app measures one ship of a server-only branch on the new release (owner: lifecore-app session).

## Acceptance Criteria

- A ship whose target does not move between the tests and the lock runs the `pre-merge` commands once.
- `lab/race.sh` in ship mode with the hook as the test reports fewer suite runs per landed branch than the 2.65 of the current `bin/`, paired by seed, with 0 violations in both modes.
- `lab/recover.sh`, `REPS=5 lab/lock.sh`, `lab/ship-checks.sh` and `lab/polyship-checks.sh` pass.
- In lifecore-app a server-only branch runs `Server/check.sh` once per ship: about 2 min 39 s of gate, not two runs.
- Phase 2: a project ships a documents-only branch with no agent call and without `review=off` typed for that run.

## Dependencies

- `@.archcore/conventions/changing-the-merge-flow.rule.md`: the change lands from a worktree with `bin/merge.sh`; the failing check comes before its fix; the race run and its `REPORT.md` line; the tag.
- `@.archcore/architecture/merge-sh.spec.md`, the `--no-ff` constraint: every first-parent commit of the target is a tree the pre-merge hook tested. It holds: with the target an ancestor of the tested commit, the merge commit's tree is that commit's tree.
- Worktrunk 0.80: `wt merge --no-hooks` skips every hook of the merge, the background `post-merge` as well as `pre-merge` (`wt hook --help`); T4 exists for that. `wt hook` itself does not take `--no-hooks`.
- `lab/race.sh` `MODE=ship` sets `SHIP_TEST="scripts/suite.sh pre"`, another command than the hook, so today's race never reaches the new path; T5 changes that before it measures.

Hazards the tasks check or the limits name:

- A hook whose answer depends on more than the commit and the target (the network, a tool's version, the clock) is trusted for the time between the two runs: the wait for the lock. T6 writes it into the known limits.
- The record is a file an agent can write, like `wt-merge.moves`: a fence against mistakes, not against an adversary. It names one commit and one target by sha, ship.sh removes it at its start, and `polyship merge` without ship never has one.
- A kill between the green tests and the record leaves no record: the gate repeats, nothing is skipped.

## Declared Delta

- amend spec `merge-sh`: a behavior for the skipped hook; clause 7, the flags of `wt merge`; Surface, the record file
- amend spec `ship-sh`: a behavior for the record after the default gate; Surface, `ship-tested`; the constraint that names the default `SHIP_TEST`
- amend doc `known-limits`: the serial bound `3600 / T` counts only branches rebased under the lock; the trust in a hook that reads outside the tree
- amend doc `configuration` and spec `polyship-cli`: the review setting of Phase 2, when its form is chosen
- amend `README.md` lines 14 and 55 and `docs/how-it-works.svg`: "runs the tests again"
- create checks S11–S13 in `lab/ship-checks.sh` and R23 in `lab/recover.sh`
- none adr: the choice between dropping the repeat and moving the gate under the lock is the owner's to accept when Phase 1 lands
