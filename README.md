# Polyship

**A local merge queue for coding agents.** Each agent works in its own Git worktree of the same clone. When the task is done, it commits and runs `polyship ship`.

[**Example**](example/) · [Quick start](#quick-start) · [Install or update](#install-or-update) · [Agent setup](INSTALL.md) · [CLI](docs/reference.md)

![Claude Code, Codex and OpenCode send their branches to Polyship for review and tests. Passing branches merge into main one at a time.](docs/queue.svg)

Polyship reviews and tests branches in parallel, then merges them **one at a time**. If `main` changed while a branch was waiting, Polyship rebases it and reruns your tests. If they fail, the branch stays out of `main`.

[Run the demo without an agent or API key →](example/README.md#run-it-without-an-agent)

## What goes in your repo?

| You add | Who uses it |
| --- | --- |
| [`.config/wt.toml`](example/app/.config/wt.toml) | [Worktrunk](https://worktrunk.dev) (`wt`) runs your setup and test commands. |
| [A Shipping section](example/app/AGENTS.md) in `AGENTS.md` or `CLAUDE.md` | Each agent knows when to run `polyship ship` and when to stop. |

Install the CLI once per machine. No scripts to copy or CI server to run. Exit `0` means the branch is on the **local** target. [Pushing to a remote](docs/reference.md#push-after-merging) is opt-in.

## Quick start

Paste this into your coding agent in the project. The agent will verify setup with a temporary local merge.

```text
Set up Polyship in this repo. Use our tests and keep merges local.
Follow https://raw.githubusercontent.com/ivklgn/polyship/main/INSTALL.md
```

**Use trusted repositories only.** Polyship runs your project hooks. Check which provider will receive your code. The reviewer only needs read access. The agent working on the task makes the edits.

## Install or update

On macOS or Linux, use the same command for the first install and every update.
You need Bash 3.2+, Git 2.40+, Perl, curl, tar, shasum or sha256sum, and [Worktrunk](https://worktrunk.dev) 0.80+.
For review, configure an [agent CLI](docs/reference.md#choose-the-agent).
If you use Homebrew and need Worktrunk, run `brew install worktrunk && wt config shell install`.

```sh
export PATH="$HOME/.local/bin:$PATH"
(
  set -e
  installer=$(mktemp)
  trap 'rm -f "$installer"' EXIT
  curl -fsSL https://raw.githubusercontent.com/ivklgn/polyship/main/install.sh -o "$installer"
  sh "$installer"
  command -v polyship
  polyship --version
)
```

Check that the printed version matches the [latest release](https://github.com/ivklgn/polyship/releases/latest).
If needed, add the `export PATH` line to `~/.zshrc` for zsh or `~/.bashrc` for interactive Bash.
Make sure your agent sees the same command. Run `polyship check` to test the installation in temporary
repositories. Allow several minutes.

**Roll back or pin a version.** Replace `sh "$installer"` above with
`POLYSHIP_VERSION=v0.6.1 sh "$installer"` for that release. The next install without a pin picks the latest again.

One install serves all your projects. Updating switches the command and keeps older versions for running tasks.
It leaves project files alone. Review the [Shipping instructions](#tell-your-agents) after an update and
keep your project's reviewer, tests and push policy. [Custom paths and troubleshooting](docs/reference.md#installation)

<details>
<summary><strong>Set up a project by hand</strong></summary>

Add your commands to `.config/wt.toml`. This example uses npm. [See other stacks](docs/reference.md#project-hooks).

```toml
[post-start]             # optional setup for new Worktrunk worktrees
deps = "npm ci"

[pre-merge]              # the tests that must pass before a merge
test = "npm test"
```

Review the hooks before approving them with `wt config approvals add --yes`. Commit the config and the [agent instructions](example/app/AGENTS.md) before creating task worktrees.

</details>

## Tell your agents

Copy this into `AGENTS.md` or `CLAUDE.md`. Replace `main` if your default branch differs.

If everyone uses the same [reviewer](docs/reference.md#choose-the-agent), put it in the command below, for example `polyship ship -o agent=opencode`. Otherwise keep the template. Polyship selects a sole supported CLI automatically.

```markdown
## Shipping

- Work in a task worktree. Never commit, merge or reset on `main`.
- Commit your changes and explain why in the commit message.
- Run `polyship ship` in the foreground from the clean worktree. Do not pipe it.
- Use the project's required reviewer. If none is required, use the user's
  choice for this project. Add `-o agent=NAME` with that CLI's name and keep
  all other arguments. If the chosen CLI is missing, stop and report it.
- Without a preference, Polyship selects a sole CLI. If it reports multiple
  CLIs, ask which one may review the code and retry with that option.
  Never guess or disable review to bypass this error.
- Exit 0 means merged locally. Only then report success. Do not push.
- On exit 5, stop and preserve the recovery records. Compare the original
  and rewritten commits, then report the evidence to the owner before any reset or retry.
- Exit 6 means you have work to do. For `REVIEW FIX`, verify the finding,
  fix it and commit. For `CONFLICT FIX`, read both commits and resolve the files.
  Besides the conflicted files, change only files the original commit changed.
  Put edits to any other file in a separate commit after the rebase.
  If the whole commit is already on the target, verify it and follow Polyship's
  duplicate instructions before continuing. Stage the files and run
  `GIT_EDITOR=true git rebase --continue` until done. Repeat the same ship
  command. Stop if you make no progress.
- On exit 3 or incompatible requirements, ask the owner to choose. Leave any
  rebase open. For other errors, report the code and reason. Never raise permissions.
```

## How it works

1. **Review.** Your CLI reviews the branch using its own settings. If it finds a problem, the agent that ran `ship` fixes it, commits and runs `ship` again. Already reviewed? Add `-o review=off`.
2. **Tests.** Polyship rebases onto the current target if needed and runs your `[pre-merge]` hook before joining the queue. **Without a test hook, code can merge untested.**
3. **Merge.** One lock covers all worktrees in the clone. Polyship reuses the test result only if the same commit can merge unchanged. Each branch gets a merge commit.

**Rebase conflict?** Polyship releases the lock. The agent that ran `ship` resolves the conflict and retries. If you ran it by hand, [follow the steps for exit 6](docs/reference.md#fix-and-retry). A product choice goes to the owner.

<details>
<summary>Supported agents and custom adapters</summary>

Polyship supports `agy`, `claude`, `codex`, `copilot`, `gemini`, `grok`, `opencode` and `zcode`. [Choose a CLI or override its settings](docs/reference.md#choose-the-agent).

If a project requires a particular skill, use `polyship ship -o agent=claude -o review_skill=team:review`
or a [trusted adapter](docs/reference.md#skill-proof-for-custom-adapters) for your CLI.
Missing proof stops shipping even if the reviewer says `REVIEW OK`.
`review_how` alone only supplies [review instructions](docs/reference.md#review-requirements).

A custom `polyship-agent-NAME` runs in the task worktree with no arguments. It reads a prompt on stdin, writes the final answer to stdout and diagnostics to stderr, and exits zero on success. Forward the environment to its tools. [Adapter contract and example](docs/reference.md#connect-another-cli)

</details>

Use `polyship history` to find a run across worktrees and `polyship logs <id>` to inspect it.
By default Polyship saves a local summary for 90 days. To keep detailed output for 7 days, run `polyship ship -o logs=full`. [Run logs and privacy](docs/reference.md#logs)

[Exit codes](docs/reference.md#exit-codes) · [Options and agent adapters](docs/reference.md) · [Detailed diagram](docs/how-it-works.svg) · [Measurements](measurements/REPORT.md) · [Known limits](.archcore/architecture/known-limits.doc.md)

[Contributing](CONTRIBUTING.md) · [MIT license](LICENSE)
