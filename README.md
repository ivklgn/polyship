# polyship

**Run many coding agents on one repository. Their branches land on `main` one at a time, tested.**

Each agent works in its own git worktree. When its task is done, it commits and runs `polyship ship`. polyship
reviews the branch, runs your tests and merges it into `main`. Merges wait in one queue for the whole repository,
so `main` never gets a tree that was not tested. Exit code 0 means the branch is on `main`.

## How it works

1. **Review.** Your selected agent reviews the branch and commits fixes for what it finds.
2. **Tests.** Your tests run on the branch, outside the queue, so a red branch does not hold anyone up.
3. **Queue.** The branch waits for the repository lock. Under it, polyship rebases the branch onto `main` and
   merges with a merge commit. If `main` moved since the tests, the tests run again on the rebased branch first.
   Every first-parent commit of `main` is a tested tree.
4. **Conflicts.** If another session touched the same lines, an agent resolves the conflict with the intent from
   the commit messages, and the branch goes back to the queue. If the two sides want different product behavior,
   polyship stops and asks you.

polyship is a few bash scripts on top of [Worktrunk](https://worktrunk.dev) (`wt`). It knows nothing about your
stack: you give it the install and test commands.

## Install

**Let your agent do it.** Paste this into Claude Code or Codex, in the repository you want to set up:

```text
Install polyship into this repository: follow https://github.com/ivklgn/polyship/blob/main/INSTALL.md
```

The agent finds your install and test commands, sets everything up, ships a throwaway branch to prove it works,
and reports what it did.

**Or by hand**, once per machine (macOS or Linux):

```bash
brew install worktrunk && wt config shell install
curl -fsSL https://raw.githubusercontent.com/ivklgn/polyship/main/install.sh | sh
```

The installer checks the release's sha256 and links `~/.local/bin/polyship`. Nothing is copied into your
repositories. Run the same command again to update; `POLYSHIP_VERSION=v0.1.0` picks a release.

Needs bash, git 2.40+, Worktrunk 0.80+ and perl. perl is already on macOS and on Debian and Ubuntu; polyship uses it
for the repository lock (`flock(2)`), which the kernel releases even when a session is killed.

## Quick start

In your repository, tell Worktrunk how to prepare a worktree and how to test it. Commit the file:

```toml
# .config/wt.toml
[post-start]        # runs when a worktree is created
deps = "npm ci"

[pre-merge]         # the gate: runs before the queue, and again under the lock if main moved since
test = "npm test"
```

Approve the hooks once, so agents are never stopped by a prompt:

```bash
wt config approvals add --yes
```

Then, in any worktree with a committed task:

```bash
polyship ship
```

To see three sessions land at once without any agent, run [example/demo.sh](example/README.md) (about 15 seconds).

## Configure

Settings are command arguments, `-o KEY=VALUE`, repeatable; the last one wins. There is no settings file, and
variables left in your shell do not reach the scripts. `polyship config -o …` prints every setting with its value
and source; an unknown key or a bad value stops the command with exit 2.

| Key | Default | What it does |
|---|---|---|
| `target` | Worktrunk's default branch | The branch every session merges into. |
| `push` | none | A remote. Under the lock: take its target first, push each merge, land only what it took. |
| `review` | `on` | `off` skips the review step. |
| `review_how` | correctness, the task in the commits, tests | How the agent reviews: your review skill or checklist. |
| `agent` | `claude`, else `codex` | Built-in agent, installed adapter name, or absolute path to an executable adapter. |
| `model` | `sonnet` for `claude`, else CLI default | Model passed to the selected adapter. |
| `effort` | `medium` for `claude` and `codex`, else CLI default | Reasoning effort: `claude --effort`, Codex `model_reasoning_effort`, `SHIP_EFFORT` for an adapter. Other built-ins refuse it. |
| `test` | `wt hook pre-merge --yes` | The tests before the queue. |
| `prepare` | none | A command run under the lock before the merge, for worktrees that skipped `post-start`. |
| `rounds` | `10` | Merge rounds per run. |
| `stale_index_lock` | `60` | Seconds after which a git lock file counts as left by a killed command. |

### Common setups

Agent worktrees start from `origin/main` (Claude Code and Codex usually do this). Push each merge, or the next
session starts from old code:

```bash
polyship ship -o push=origin
```

Your project has its own review skill or checklist:

```bash
polyship ship -o review_how='with /codereview'
polyship ship -o review_how='against docs/review-checklist.md'
```

The session already reviewed its work (for example, an orchestrator ran a review stage):

```bash
polyship ship -o review=off
```

### What a ship costs

The agent runs once per ship for the review, and once per rebase conflict. Every agent run is billed by your agent CLI.
The review is the most expensive part: on a strong model at high effort it can take 10 minutes and many tokens, on
every ship of every session. So polyship does not take your CLI's interactive defaults: `claude` runs on `sonnet` at
`medium` effort, `codex` on its own model at `medium` effort. The first line of the review names what runs:

```text
ship: review by claude (model sonnet, effort medium)
```

Pay more only where it pays off, or skip the review when another step already did it:

```bash
polyship ship -o model=opus -o effort=high      # a stronger review
polyship ship -o review=off                     # the session already reviewed this commit
```

A review skill in `review_how` can start its own subagents on their own models; check what it runs before you
make it the default of every ship. Other built-in agents run on their CLI's default model: set `model` for them.

### Choose the agent

The same agent reviews the branch and resolves rebase conflicts. Built-in names are
`claude`, `codex`, `opencode` (OpenCode 2.x with `run --standalone --auto`), `agy`
(Antigravity), `copilot`, `gemini`, `grok` and `zcode` (Z.AI). Install and authenticate
the CLI you select. OpenCode accepts provider/model IDs from `opencode models`. For
ZCode itself, select the model in its own configuration.

```bash
polyship ship -o push=origin -o agent=opencode -o model=opencode/deepseek-v4.1-flash-free
polyship ship -o agent=agy
polyship ship -o agent=zcode
```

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
args=(--print --force --output-format text)
[ -z "${SHIP_MODEL:-}" ] || args+=(--model "$SHIP_MODEL")
exec cursor-agent "${args[@]}" "$(cat)"
```

```bash
chmod +x ~/.local/bin/polyship-agent-cursor
polyship ship -o agent=cursor
```

A successful process exits zero. A review answer ends with `REVIEW OK` or
`REVIEW BLOCKED: <reason>`. A conflict requiring the owner ends with
`OWNER DECISION NEEDED: <A> vs <B>`. For a JSON-producing CLI, extract the final
assistant answer in the adapter. Keep tool output and progress messages on stderr.
A nonzero process exit stops shipping, even if the output contains an approval.

The team merges into `develop`, not `main`:

```bash
polyship ship -o target=develop
```

Some worktrees skip `post-start` (Codex sessions, a plain `git worktree add`), so dependencies may be missing:

```bash
polyship ship -o prepare='[ -d node_modules ] || npm ci'
```

A slow suite runs once per ship when `main` does not move between the tests and the lock. To keep the queue
clear of red branches at a lower cost, run the fast unit tests before the queue and the full suite as the gate
under the lock:

```bash
polyship ship -o test='npm run test:unit'
```

Combined, as one project writes it into its agent instructions:

```bash
polyship ship -o push=origin -o review_how='with /codereview' -o test='npm run test:unit'
```

### `.config/wt.toml` for your stack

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

## Tell your agents

Add this to `CLAUDE.md` or `AGENTS.md`, with your command and its arguments:

```markdown
## Shipping

- A task ends with `polyship ship`. Commit first. Exit code 0 means the branch is on the target.
- `polyship ship` runs for minutes (review, tests, the queue). Run it in the foreground and wait for its exit
  code; do not end your turn while it runs, and do not report the task shipped without exit code 0.
- Do not pipe `polyship ship` into `tail` or `head`: the pipe hides its exit code. If the code or the output is lost
  anyway (a tool limit moved the run to the background), read `$(git rev-parse --git-dir)/ship-result`, a line
  `<exit code> <time> <branch>`, and `ship.log` next to it.
- `main` moves only by `polyship ship`: never merge, reset or commit on `main` by hand.
- Write the intent of the task into the commit message, not only what changed.
- If a conflict is between two incompatible product behaviors, do not choose. Leave the rebase open
  and ask the owner, with both options (`polyship ship` exits with 3).
- Exit code 5 means lost commits: run the `git reset --hard` command from the message. If the tree has
  uncommitted changes, `git stash -u` first and `git stash pop` after: the reset deletes them.
```

The intent has to be in the commit messages because an agent that later resolves a conflict sees only the
commits, not your chat.

## Exit codes

| Exit | `polyship ship` | `polyship merge` |
|---|---|---|
| 0 | The branch is on the target. | Same. |
| 1 | The tests failed, the review blocked, or there is no progress. | `prepare` failed, a fresh git lock file is in the way, or (`push`) the fetch or the push failed; the target is back where it was. |
| 2 | Not ready: on the target, a detached HEAD, uncommitted changes, an open rebase, a bad argument, or `merge.sh` refused (below). | Run by `ship.sh`'s agent, no target branch, a bad argument, or (`push`) a local commit on the target that the remote lacks. |
| 3 | The owner must choose between two product behaviors. The rebase stays open. | |
| 4 | The target, a remote or `.git/hooks` changed while the agent ran, other than by another session's `merge.sh`. Run again. | |
| 5 | The branch is on the target, but its commits are not. Run the `git reset --hard <tip>` from the message (`git stash -u` first if the tree has changes). | Same. |
| other | | The code from `wt merge`. |

A `polyship ship` run that got as far as its review, rebase, tests or merge ends with one line that says where its
time went, for example `ship: time: review 29 s, rebase 0 s, tests 5 s, merge 16 s`; `merge` includes the wait for
the lock, which `merge.sh` prints by itself. Every `polyship ship` run leaves `ship-result` (`<exit code> <time> <branch>`) and `ship.log` (its whole output)
in the worktree's git dir, next to `ship-review.log`, `ship-test.log` and `ship-conflict.log`.

## How many agents, and how safe

polyship was measured before release. The data and the method are in [measurements/REPORT.md](measurements/REPORT.md).

- **20 Claude Code sessions** worked at once on tasks that touch the same files. 20 of 20 landed. Every commit
  on `main` passed the tests.
- **3,000 simulated sessions** (300 runs of 10), with random conflicts, flaky tests and `kill -9` at random
  moments. No lost work, no untested commit on `main`, no stuck queue.
- **300 kills** at a random moment of `ship.sh`, followed by the recovery that its messages ask for. 0 lost, 0 stuck.
- Each failure found on the way has its own replay test (195 checks). They run on every change.
- Codex was measured once: 4 of 10 sessions landed. The other 6 did not finish (most ended their turn while
  `ship.sh` still ran), and none of them broke `main`. The agent instructions above tell agents to wait for the
  exit code.

| Test suite | Sessions at once (tasks of ~30 min) | Wait for the lock (p95) |
|---|---|---|
| 15 s | 30 | under 15 s |
| 3 min | 3 to 4 | under 5 min |

In practice you hit another limit first: the attention you need to follow several agents. That limit was
4 to 5 sessions in our own logs.

What the queue cannot catch: two agents writing the same helper twice, or one task quietly changing another
task's behavior while the tests stay green. The review step and your tests are where these get caught.

## Diagrams

![Many agents commit, review and test in parallel worktrees, then wait for one repository lock, under which merge.sh rebases, runs the pre-merge tests again if the target moved and brings the branch in with a merge commit; a conflict goes to an agent and back to the queue, or to the owner](docs/how-it-works.svg)

```mermaid
flowchart LR
  A1[Agent 1] & A2[Agent 2] & A3[Agent 3] --> S[ship.sh: review, tests]
  S --> L{{one lock}}
  L --> M[rebase, tests, merge commit]
  M --> T[(main)]
  M -- conflict --> R[agent resolves] --> L
```

## Reference

`polyship ship [-C DIR] [-o KEY=VALUE]...` (`bin/ship.sh`): review, tests, merge, conflict rounds.
`polyship merge [-C DIR] [-o KEY=VALUE]... [wt merge flags]` (`bin/merge.sh`): only the locked merge.
`polyship config [-o KEY=VALUE]...`: every setting with its value and source. `polyship check`: the replay tests
against the installed version. `polyship --version`.

[polyship command spec](.archcore/architecture/polyship-cli.spec.md) ·
[release spec](.archcore/architecture/polyship-release.spec.md) ·
[ship.sh spec](.archcore/architecture/ship-sh.spec.md) ·
[merge.sh spec](.archcore/architecture/merge-sh.spec.md) ·
[Known limits](.archcore/architecture/known-limits.doc.md) ·
[Measurements](measurements/REPORT.md)

See [CONTRIBUTING.md](CONTRIBUTING.md). polyship is released under the [MIT License](LICENSE).
