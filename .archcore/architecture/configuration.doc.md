---
title: "Configuration & environment surface"
status: accepted
tags:
  - "architecture"
  - "config"
---

Source: the key table in `@docs/reference.md` (Options), `@bin/polyship`, `@install.sh` and the headers of `@bin/lib.sh`, `@bin/merge.sh`, `@bin/ship.sh`; the project-side contract is the Worktrunk hook config `.config/wt.toml` of the adopter. Names and purpose only.

## Merge (bin/merge.sh, bin/lib.sh)
- MERGE_TARGET — the branch every session merges into; default from `wt config state default-branch`
- MERGE_PUSH — a remote: under the lock take its target before each merge, push each merge, land only what it took; unset means local only
- MERGE_PREPARE — `sh -c` command run under the lock before the merge, for worktrees that skipped `post-start`
- MERGE_STALE_INDEX_LOCK — seconds after which an `index.lock`, the target's ref lock, `packed-refs.lock` or an open rebase's branch ref lock counts as left by a killed git command (default 60, `@bin/merge.sh`, `@bin/ship.sh`)
- MERGE_EVENTS — file that receives JSON lines of lab events; unset outside the lab
- MERGE_TESTED — set by ship.sh for merge.sh: the commit its gate passed; while HEAD is that commit, the target is in it and the tree is clean, merge.sh skips the `pre-merge` hook. Not a setting: `@bin/polyship` drops a value from the caller's shell

## Ship (bin/ship.sh)
- SHIP_TEST — the test command before the queue; default `wt hook pre-merge --yes --target=<target>`. Set to another command, the hook also runs under the lock
- SHIP_AGENT — explicitly selected built-in CLI, installed `polyship-agent-NAME` or absolute adapter path. Without it @bin/agents.sh looks for one executable built-in for review. Zero or multiple matches require an explicit choice for review. A conflict uses the same reviewer when available.
- SHIP_MODEL — explicit model ID for review and conflict advice. Omit to use the CLI settings. ZCode only supports its own model configuration.
- SHIP_EFFORT — explicit reasoning effort for `claude --effort`, Codex `model_reasoning_effort` or an external adapter. All CLIs keep their own effort when unset.
- SHIP_REVIEW — `0` skips review. Without an explicit `SHIP_AGENT`, conflicts then return to the caller with exit 6 without calling a CLI.
- SHIP_REVIEW_HOW — how the agent reviews, appended to the review prompt; default `for correctness, the task in the commit messages, tests`; naming a skill here alone requests no proof
- SHIP_REVIEW_SKILL — require an exact skill name on the review. For a custom adapter, the caller supplies SHIP_REVIEW_ID and SHIP_REVIEW_HEAD for the current invocation. The adapter confirms all three values on fd 3 after checking its host events.
- SHIP_ROUNDS — merge rounds in one invocation for custom conflict resolvers, default 10. The caller makes a new invocation after exit 6.
- SHIP_AGENT_RUN — set by ship.sh for its agent runs to this repository's git common dir; merge.sh refuses to run in that repository

## Arguments (bin/polyship)
`@bin/polyship` takes settings only as `-o KEY=VALUE` and sets the variables above from them; an omitted option discards any inherited value. The logs option sets POLYSHIP_LOG_MODE to summary by default, full for archived output or off to skip archiving. Other keys: target → MERGE_TARGET, push → MERGE_PUSH, prepare → MERGE_PREPARE, test → SHIP_TEST, agent → SHIP_AGENT, model → SHIP_MODEL, effort → SHIP_EFFORT, review (on/off) → SHIP_REVIEW, review_how → SHIP_REVIEW_HOW, review_skill → SHIP_REVIEW_SKILL, rounds → SHIP_ROUNDS, stale_index_lock → MERGE_STALE_INDEX_LOCK. `polyship config` prints each with its source. Contract: `.archcore/architecture/polyship-cli.spec.md`.

## Install (install.sh)
- POLYSHIP_VERSION — the release to install, `vX.Y.Z`; default `latest`
- POLYSHIP_INSTALL_DIR — the directory of the `polyship` link; default `~/.local/bin`
- POLYSHIP_BASE_URL — replaces the release download URL (a fork, or `file://` for a local build)
- XDG_DATA_HOME — the install root, `polyship/<X.Y.Z>/` under it; default `~/.local/share`

## Worktrunk hooks (the adopter's `.config/wt.toml`)
- `[post-start]` — commands that prepare a new worktree (dependency install)
- `[pre-merge]` — the gate: run before the queue, and again under the lock only when what lands there is not the commit it passed
- `[post-merge]` — run after the merge in the target's checkout, by `wt merge` or, after a skipped gate, by merge.sh

## Lab inputs
- RUNS, N, MODE, SEED, OUT, FILES, EDITS, LINES, P_DEP, P_DUP, DEP_POLICY, DEP_WAIT (`@lab/race.sh`); PUSH (`@lab/race.sh`); SUITE, START_WINDOW, CAP, CLUSTERS, BIN, SHIP_AGENT_MODEL, SHIP_AGENT_EFFORT, SWARM_AGENT, SWARM_REVIEW, SWARM_PUSH (`@lab/swarm.sh`); REPS, LAB (`@lab/suite-time.sh`); REPS, W, MERGE_SH (`@lab/lock.sh`); BIN (`@lab/recover.sh`); N, SUITE_SLEEP, BAD (`@lab/merge-batch.sh`); HOME, POLYSHIP_BASE_URL (`@lab/polyship-checks.sh`, both set to throwaway paths)
- `@lab/swarm.sh` requires an explicit `SWARM_AGENT` (claude or codex) before launching real sessions.