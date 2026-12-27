# Polyship CLI reference

[Quick start](../README.md#quick-start) · [Setup for agents](../INSTALL.md) · [Project hooks](#project-hooks) · [Exit codes](#exit-codes) · [Logs](#logs)

Run commands from the task worktree. Use `-C DIR` to run from another directory.

| Command | Purpose |
| --- | --- |
| `polyship ship [-C DIR] [-o KEY=VALUE]...` | Review, test and merge the current branch. Return fixes and rebase conflicts to the caller. |
| `polyship merge [-C DIR] [-o KEY=VALUE]... [FLAGS]` | Only the locked merge. Extra flags go to `wt merge`. No review or conflict agent. |
| `polyship history [-C DIR] [--json]` | List archived runs across worktrees. |
| `polyship logs [-C DIR] [ID] [--stage NAME] [--path]` | Read a run, follow output with `--follow`, or get the path. |
| `polyship config [-o KEY=VALUE]...` | Show each setting and its source. A blank default means no override. This command does not run or authenticate the CLI. |
| `polyship check` | Run the recovery tests in temporary repositories. |
| `polyship --version` | Show the installed version or `dev` in a source checkout. |

## Installation

[Install or update](../README.md#install-or-update) once per machine. The [installer](../install.sh)
checks the SHA-256 checksum, verifies the release files and runs the selected version before switching
the command link. A running task keeps using its original version.

| Installer variable | Default | Use |
|---|---|---|
| `POLYSHIP_VERSION` | `latest` | Select a tag for this install, including a rollback, e.g. `POLYSHIP_VERSION=v0.6.1 sh "$installer"`. |
| `POLYSHIP_INSTALL_DIR` | `$HOME/.local/bin` | Absolute directory for the command link. Put this directory on PATH. |
| `XDG_DATA_HOME` | `$HOME/.local/share` | Absolute data directory. Releases live under `polyship/<version>/` inside it. |
| `POLYSHIP_BASE_URL` | GitHub release download URL | A trusted directory containing both `polyship.tar.gz` and `checksums.txt`. |

Keep custom paths on every update. If `polyship --version` differs from the installer output,
check `command -v polyship` for another copy earlier on PATH. If a file or directory already occupies
the command path, inspect it first or choose another install directory.

The installer leaves a damaged version directory untouched. Switch to a known good release first.
Once all tasks using the damaged version have finished, move that directory aside and reinstall.
Keep it for diagnosis until `polyship check` succeeds.

## Options

Repeat `-o KEY=VALUE` to combine options. The last value for a key wins. Keep the exact command in your
agent instructions. The launcher takes its settings from arguments only. Unknown keys exit with code 2.

| Key | Default | What it does |
|---|---|---|
| `target` | Worktrunk's default branch | The branch every session merges into. |
| `push` | none | Fetch the target and push the merge to this remote. |
| `review` | `on` | `off` skips the review step. |
| `review_how` | correctness, the task in the commits, tests | Instructions for the reviewer. For mandatory checks see [review requirements](#review-requirements). |
| `review_skill` | none | Require the adapter to verify that this skill ran in the current review. Use the exact name without a leading slash. |
| `agent` | Sole supported CLI for review | Built-in agent, installed adapter name, or absolute path to an executable adapter. |
| `model` | CLI default | Override the model for review and conflicts. ZCode uses its own settings. |
| `effort` | CLI default | Reasoning effort: `claude --effort`, Codex `model_reasoning_effort`, `SHIP_EFFORT` for an adapter. Other built-ins refuse it. |
| `test` | `wt hook pre-merge --yes` | The tests before the queue. |
| `prepare` | none | Run a command under the lock before the merge. |
| `rounds` | `10` | Merge rounds per run for custom resolvers. Does not retry an agent. |
| `logs` | `summary` | Record run metadata. Choose `full` to archive output or `off` to skip the archive. See [Logs](#logs). |
| `stale_index_lock` | `60` | Seconds after which a git lock file counts as left by a killed command. |

### Common commands

```sh
polyship ship -o agent=codex
polyship ship -o target=develop
polyship ship -o agent=claude -o review_skill=team:review
polyship ship -o review_how='against docs/review-checklist.md'
polyship ship -o review=off
```

Use `-o review=off` on its own to avoid reviewer calls. Add `-o agent=NAME` if you still want advice on rebase conflicts.

### Push after merging

If the project allows direct pushes and new worktrees start from `origin/main`, use:

```sh
polyship ship -o push=origin
```

This fetches the target, merges and pushes under the lock. Exit 0 means the remote also has the merge.
Each clone has its own lock. If another machine pushes first, Polyship retries on the new target.
It refuses to publish unrecorded local commits on that target (exit 2).

### Test before the queue

By default the pre-merge hook runs before the queue. If the branch already contains the target and
the tested commit can merge unchanged, the hook need not run twice. A rebase conflict defers tests
until the conflict is resolved. Keep the full suite in `[pre-merge]` in all cases.

To get fast feedback, run only unit tests before the queue. With this override the full hook still
runs under the lock even when the target has not moved.

```sh
polyship ship -o test='npm run test:unit'
```

`-o prepare='[ -d node_modules ] || npm ci'` runs under the lock. It is too late to install
dependencies for the first test run. If a worktree skips `post-start`, put any required setup
in `[pre-merge]` before the tests.

### Choose the agent

You can use different agents to write and review code. When review is on, the same CLI advises on conflicts.

- Set `-o agent=NAME` to choose explicitly, including when several CLIs are installed.
- Otherwise Polyship looks for executable built-ins on `PATH`: `agy`, `claude`, `codex`, `copilot`, `gemini`, `grok`, `opencode` and `zcode`. Exactly one is selected automatically. With zero or several, it exits 2 when an agent is needed. Custom adapters always require an explicit choice.
- With `-o review=off` and no explicit agent, a conflict goes straight to the caller (exit 6). Even a single installed CLI stays idle.

```sh
polyship ship -o agent=opencode
polyship ship -o agent=codex
polyship ship -o agent=claude
```

Check the CLI's provider and model before running it on private code. A CLI can use a remote model
without a login. If the project requires a specific reviewer, include it in the shared shipping
command even when only one CLI is installed. A missing reviewer stops the run without a fallback.

If each developer chooses a reviewer, leave personal choices out of the shared command.
When Polyship reports multiple CLIs, append one of the listed options to the original command.
For example, if you chose Codex for a branch targeting `develop`, retry with
`polyship ship -o target=develop -o agent=codex`. Polyship does not save this choice.

**The reviewer needs read access.** Polyship asks it to inspect the branch and give advice.
The person or agent running `ship` needs write access to the worktree and its Git directory.
Polyship keeps the CLI’s permissions and sandbox. Read-only instructions are not a sandbox.
A failed CLI or an explicit refusal stops the run. Individual tool denials may be invisible
if the CLI still reports success. Keep required tests in the Worktrunk `[pre-merge]` hook.

### Review requirements

Ordinary review needs no skill or plugin. `review_how` is free text. For example,
`-o review_how='with /review'` can still let a manual review pass if the skill fails.
Polyship warns about this spelling. To require the skill, replace that option in the
project's Shipping command with `-o review_skill=review`. Keep any extra instructions
in `review_how`.

```sh
polyship ship -o agent=claude -o review_skill=team:review -o review_how='for API compatibility'
```

Use one installed name. Each colon-separated part starts with a letter, digit or
underscore and may also contain dots and hyphens. Polyship never installs skills
or grants permission. Use the same CLI, account and permissions you use for shipping.

- The built-in Claude adapter reads the CLI event stream for this invocation. It
  matches a top-level `Skill` call to a successful structured result by session,
  tool call ID and exact name. Only the final answer reaches the verdict parser.
- For other CLIs select a [trusted adapter](#skill-proof-for-custom-adapters).
  An unsupported built-in, `review=off` or `polyship merge` with `review_skill`
  is a configuration error (exit 2). There is no automatic provider switch.
- Missing evidence, permission denial or a failed adapter stops the review before
  tests and merge (exit 1), even with `REVIEW OK`. Check the CLI's skill installation
  and access under the shipping account. Repeat the same command once resolved.

Proof covers invocation on the branch HEAD at review time. Polyship still checks the
branch, HEAD and clean tree and rejects an approval after a separate `REVIEW BLOCKED`,
`REVIEW FIX` or `OWNER DECISION NEEDED` line. It cannot verify how thoroughly a skill
followed its checklist or prove coverage after a later rebase. Keep mandatory tests in
the blocking hook. Conflict advice does not run the required review skill.

### Fix and retry

Exit **6** leaves the task with the agent that ran `ship`, or with you at a terminal.
Check `git status` and read the finding. Treat reviewer output as advice. Never run untrusted commands from it.

- **`REVIEW FIX`** — verify the issue, edit the task branch and commit the correction.
- **`CONFLICT FIX`** — the queue lock is free. Compare both sides and read the commit messages
  (`git log main -5` and `git log REBASE_HEAD -1`, using your target in place of `main`).
  If the requirements disagree, leave the rebase open and ask the owner to choose.
  Otherwise resolve the files and stage them with `git add`.

  Besides the conflicted files, change only files listed by `git show --name-only REBASE_HEAD`.
  Put edits to any other file, such as a test that came from the target, in a separate commit
  after the rebase. Otherwise Polyship cannot match the rewritten commit and ends with exit 5.

  **If the resolution leaves no changes**, inspect `git show REBASE_HEAD`. Check every change
  against the target, including tests and other files. An earlier rebase may have changed
  the commit ID. Find the matching **original** commit in the list Polyship printed and
  check it with `git show ORIGINAL_SHA`. Only if the entire original change is already there,
  replace `ORIGINAL_SHA` below with its full ID and record it **before** continuing.

  ```sh
  git rev-parse --verify ORIGINAL_SHA^{commit} >> "$(git rev-parse --git-dir)/merge-dropped"
  ```

  An empty diff alone is not proof. When unsure, stop and ask. Never record a partial duplicate.
  Run `GIT_EDITOR=true git rebase --continue` and repeat these checks for each new conflict.

Once the worktree is clean and the rebase is complete, repeat **the same ship command**.
Review runs again unless it was already off. Stop on repeated findings with no progress.
If access is denied, inspect `git status` and `git diff`, report the error and keep the current permissions.

### What a ship costs

Each attempt with review on normally costs one review plus one call if the rebase conflicts. A retry after a fix is a new attempt.
The CLI controls billing, model and effort. A review skill can launch additional agents.
The log distinguishes explicit overrides from settings left to the CLI:

```text
ship: review by opencode (model CLI default, effort CLI default)
```

To override the model or effort, pass `-o model=MODEL` or `-o effort=LEVEL` with a supporting
agent. These options apply to review and conflicts. Each omitted setting stays with the CLI.

**Upgrading from v0.4.0?** Check your CLI's model, cost and access settings before the first run.
Polyship used to choose a reviewer, set model or effort defaults and bypass permission prompts.
With multiple CLIs, add `-o agent=NAME` to your command or follow the [shipping template](../README.md#tell-your-agents).

### Connect another CLI

Put an executable named `polyship-agent-NAME` on your PATH and select it with
`-o agent=NAME`. Names accept ASCII letters, digits, hyphens and underscores.
You can also pass an absolute executable path, including spaces.
Built-in names take precedence. The adapter runs in the task worktree once per review
or conflict. It reads the complete prompt on stdin, writes the assistant's answer
to stdout and diagnostics to stderr, and waits for the CLI to finish. It inherits
the optional `SHIP_MODEL` and `SHIP_EFFORT` and the repository marker `SHIP_AGENT_RUN`. Forward both
the working directory and environment to the CLI and its tools.

For example, save this as `~/.local/bin/polyship-agent-cursor` for a Cursor CLI
installation that provides `cursor-agent --print`:

```bash
#!/usr/bin/env bash
set -eu
args=(--print --output-format text)
[ -z "${SHIP_MODEL:-}" ] || args+=(--model "$SHIP_MODEL")
exec cursor-agent "${args[@]}" "$(cat)"
```

```bash
chmod +x ~/.local/bin/polyship-agent-cursor
polyship ship -o agent=cursor
```

Exit zero and put exactly one verdict on the last nonempty line of stdout.

| Stage | Verdict |
| --- | --- |
| Review | `REVIEW OK`, `REVIEW FIX: <finding and suggested fix>` or `REVIEW BLOCKED: <reason>` |
| Conflict | `CONFLICT FIX: <how to preserve both changes>` or `CONFLICT BLOCKED: <reason>` |
| Either | `OWNER DECISION NEEDED: <A> vs <B>` |

Leave edits and Git writes to the caller. For compatibility, an explicitly installed custom conflict
resolver that completes the rebase itself can still advance to the next merge round.
For a JSON-producing CLI, extract the final assistant answer in the adapter.
Keep tool output and progress messages on stderr.
A nonzero process exit stops shipping, even if the output contains an approval.

### Skill proof for custom adapters

For a required skill Polyship gives the adapter three variables and a dedicated pipe
on file descriptor 3. `SHIP_REVIEW_ID` identifies this invocation, `SHIP_REVIEW_HEAD`
is the full commit ID and `SHIP_REVIEW_SKILL` is the exact name. Ordinary reviews and
conflict advice use the original adapter contract.

The adapter is trusted to inspect its CLI's own events. Keep the proof channel private.
Close fd 3 and remove the three variables in the child that runs the model. Preserve
`SHIP_AGENT_RUN` and the other normal settings. Check a successful matching call in
this invocation and the reviewed commit. If verification fails or the CLI has no
reliable signal, exit nonzero. Never turn assistant text into proof.

Only after successful verification, send this one line to fd 3. Keep the final
answer on stdout and diagnostics on stderr.

```bash
printf '%s %s %s\n' "$SHIP_REVIEW_ID" "$SHIP_REVIEW_HEAD" "$SHIP_REVIEW_SKILL" >&3
```

Missing, repeated or mismatched lines fail the review. A legacy adapter that only
prints a verdict cannot satisfy `review_skill`. Test both a successful run and a
denied call ending with `REVIEW OK` in a disposable repository before adoption.

## Project hooks

`[post-start]` prepares a new worktree. `[pre-merge]` is the gate. Its commands run in file order, and any
non-zero exit stops the merge.

```toml
# Node with pnpm
[post-start]
deps = "pnpm install --frozen-lockfile --prefer-offline"
[pre-merge]
lint = "pnpm lint"
test = "pnpm test"
```

```toml
# Python with uv
[post-start]
deps = "uv sync --frozen"
[pre-merge]
test = "uv run pytest -q"
```

```toml
# Go
[pre-merge]
vet = "go vet ./..."
test = "go test ./..."
```

```toml
# Rust
[pre-merge]
test = "cargo test --locked"
```

```toml
# Swift package inside an app repository, plus a repository check script
[pre-merge]
test = "swift test --package-path Packages/Core"
docs = "bash .config/docs-check.sh"
```

```toml
# Anything with a Makefile
[post-start]
deps = "make deps"
[pre-merge]
test = "make check"
```

Keep the gate fast and stable. Merges go one at a time, so of the branches that are rebased under the lock a
suite of `T` seconds lands at most `3600 / T` per hour; a branch whose gate passed on an unmoved target holds the
lock for the merge alone. A test that fails under load (a timing bound, a shared port) stops real work: make it
deterministic before it enters the gate.

## Exit codes

| Exit | `polyship ship` | `polyship merge` |
|---|---|---|
| 0 | The branch is on the target. | Same. |
| 1 | Tests failed, an agent failed or was blocked, or there is no progress. | `prepare` failed, a fresh git lock file is in the way, or (`push`) the fetch or the push failed; the target is back where it was. |
| 2 | No unambiguous agent when needed, on the target, a detached HEAD, uncommitted changes, an open rebase, a bad argument, or `merge.sh` refused (see next column). | Run by `ship.sh`'s agent, no target branch, a bad argument, or (`push`) a local commit on the target that the remote lacks. |
| 3 | The owner must choose between two product behaviors. Any open rebase stays open. | |
| 4 | The target, a remote or `.git/hooks` changed while the agent ran, other than by another session's `merge.sh`. Inspect the changes before retrying. | |
| 5 | Polyship could not verify a recorded commit. Stop and [compare the changes](#inspect-exit-5). | Same. |
| 6 | [Fix the review finding or finish the rebase](#fix-and-retry), then repeat the same command. | |
| other | | The code from `wt merge`. |

For a failed pre-merge hook, `polyship ship` returns `1`. The lower-level `polyship merge`
forwards Worktrunk's status, including `4` for a failed hook on Worktrunk 0.85.1.
It translates a `5` from Worktrunk to `1` to reserve exit `5` for unverified commits.

### Inspect exit 5

The branch may already be merged and, with `push`, published. Save your work and
check the destination before taking action. Keep the recovery records intact.

For example, a rebase may resolve a conflict in a setting and also update a new
test added on the target. The new commit touches an extra file. When Polyship
finds a candidate with matching author, time and subject in the branch history,
it prints both IDs and a read-only `git range-diff` command. Inspect each original
change, including tests. Matching metadata alone cannot show whether a change survived.

If a change was lost, keep a recovery branch at the current tip and save uncommitted
work before considering the printed reset command. For a deliberate rewrite or an
uncertain result, ask the owner to reconcile the two histories. Do not mark a
commit as a duplicate just to make the next run pass.

## Logs

During a long stage, `ship` and `merge` print the wait time to stderr once a minute,
even with `-o logs=off`. For example, `ship: waiting for review (2m)` means Polyship
is still waiting for a verdict. The reviewer may be idle. The timer restarts for
each stage, including the wait for the merge lock.

After a failure, copy the run ID printed by `polyship ship` or `polyship merge`. In any worktree of
the same repository, run the following commands. Replace `a7f3c912` with the ID you copied.

```sh
polyship history                   # newest first, across worktrees
polyship logs a7f3c912             # summary, or the full transcript if recorded
polyship logs                      # latest archived run in this worktree
polyship logs a7f3c912 --path      # absolute path to the run directory
polyship logs --follow             # follow this run (events in summary mode)
polyship logs --all --follow       # live events across worktrees
polyship history -C ../project --json
```

**By default, only the summary survives worktree removal.** It includes branch, target, commit IDs,
stage times, queue wait, gate requests and outcome. For reviews it records the CLI and explicit
overrides. Blank model and effort fields mean the CLI chose them. The archive stays local to this clone.
Git removes the worktree's pointer to its last run when it removes the worktree.
Use `polyship history` to find the ID of a run from an older version or a removed worktree,
even if you created a new worktree at the same path.

The existing latest-run files described below still contain output in the worktree's Git directory.
Read those before retrying or removing the worktree. To see the last test failure before the queue, use
`cat "$(git rev-parse --git-dir)/ship-test.log"`. For failures during the merge, read `ship.log`.

To diagnose a future failure after the worktree is gone, opt in **before** running the command.
Detailed logs can contain code, test data, credentials or private agent output. Review them before sharing.

```sh
polyship ship -o logs=full
polyship logs a7f3c912 --stage tests   # all recorded attempts in order
polyship logs a7f3c912 --stage review
polyship logs a7f3c912 --stage merge
polyship logs a7f3c912 --follow        # stream an active transcript
```

Each archive lives under `$(git rev-parse --path-format=absolute --git-common-dir)/polyship/logs/`.
The shared `polyship.log` contains timestamped key-value events. Each UTC date has one directory per
run (`HHMMSS-ID`) with a versioned `result.json`. Full mode adds `ship.log` or `merge.log`, plus stage
files such as `review.log`, `tests.log`, `tests-2.log` and `conflict-1.log` when available.
Use `-o logs=off` to skip the archive for a single invocation. Neither mode changes the latest-run files.

Queue wait is part of merge time. A gate request means Worktrunk was asked to merge with hooks.
A conflict can stop it before any test runs. In full mode Polyship extracts recognizable pre-merge
output from the merge transcript. Unknown hook times appear as `+?` in history and `null` in test
records. Only observed checks appear in `tests`. See `gate_requests` for all requests. An interrupted run has no known exit code.
A recording failure prints a warning and leaves the merge decision to the usual checks.

At the start of an archived run, or on `polyship logs --prune`, Polyship removes finished runs'
raw files after 7 days and discards oldest details above 500 MiB per repository. It retains summaries
and events for 90 days. Active runs are exempt. No background service runs.

### Latest worktree files

Wait for the command in the foreground. Piping it to `head` or `tail` can hide its exit code.
If you lose the output, check the task worktree:

```sh
dir=$(git rev-parse --absolute-git-dir)
cat "$dir/ship-result"    # <exit code> <time> <branch>
cat "$dir/ship.log"       # output of the latest run
```

Check the timestamp and branch. A killed process may leave an older result.
**Read the path printed next to `ship: exit 1` before retrying.** For a test failure before
the queue, the latest output is in `ship-test.log`. For a failure during the locked merge,
read `ship.log` instead. Another run can overwrite these files. The default archive keeps
only a summary. Use `-o logs=full` to keep separate output per run.

Other stage logs include `ship-review.log` and `ship-conflict.log`. The timing line includes
the queue wait in `merge`.

## How it works

![The full review, test, merge and conflict flow](how-it-works.svg)

The queue protects the target only when writers use it and the hook checks the behavior you care about.
A branch can contain intermediate commits that fail. Each merge commit records the final tree.
Use `git log --first-parent` to follow those merges.

[Measurements](../measurements/REPORT.md) · [Known limits](../.archcore/architecture/known-limits.doc.md) ·
[CLI spec](../.archcore/architecture/polyship-cli.spec.md) · [Release spec](../.archcore/architecture/polyship-release.spec.md) ·
[Ship spec](../.archcore/architecture/ship-sh.spec.md) · [Merge spec](../.archcore/architecture/merge-sh.spec.md)
