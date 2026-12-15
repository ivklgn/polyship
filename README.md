# Polyship

**A local merge queue for coding agents.** Each agent works in its own Git worktree of the same clone. When the task is done, it commits and runs `polyship ship`.

[**Example**](example/) · [Quick start](#quick-start) · [Agent setup](INSTALL.md) · [CLI](docs/reference.md)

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

**Use trusted repositories only.** Polyship runs your project hooks. Check which provider will receive your code. The reviewer uses its own CLI permissions and may be able to read the diff but unable to commit fixes.

<details>
<summary><strong>Set up by hand</strong> · macOS or Linux</summary>

You need Bash 3.2+, Git 2.40+, Perl, Worktrunk 0.80+ and a configured [agent CLI](docs/reference.md#choose-the-agent).

```sh
brew install worktrunk && wt config shell install  # if wt is missing
curl -fsSL https://raw.githubusercontent.com/ivklgn/polyship/main/install.sh | sh
polyship --version
```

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

With one [supported CLI](docs/reference.md#choose-the-agent) on `PATH`, Polyship uses it automatically. With several, name the reviewer in the command below, for example `polyship ship -o agent=opencode`. The reviewer can be different from the agent writing the code.

```markdown
## Shipping

- Work on a task branch in its own worktree. Never commit, merge or reset on `main`.
- Commit your changes and explain why in the commit message.
- Run `polyship ship` in the foreground from the clean worktree. Do not pipe it.
- Wait for exit 0 before reporting success. This merges locally. Do not push.
- On failure, report the exit code and the error. On exit 3, leave the rebase
  open and ask the owner to choose between the two behaviors.
```

## How it works

1. **Review.** Your chosen agent reviews the branch and can commit fixes or block the merge. It uses its own model and effort settings. Already reviewed? Add `-o review=off`.
2. **Tests.** Polyship rebases onto the current target if needed and runs your `[pre-merge]` hook before joining the queue. **Without a test hook, code can merge untested.**
3. **Merge.** One lock covers all worktrees in the clone. Polyship reuses the test result only if the same commit can merge unchanged. Each branch gets a merge commit.

**Rebase conflict?** The selected agent can resolve conflicts using the commit messages, even with review off. If it needs a product decision, it leaves the rebase open and exits with `3`.

<details>
<summary>Supported agents and custom adapters</summary>

Polyship supports `agy`, `claude`, `codex`, `copilot`, `gemini`, `grok`, `opencode` and `zcode`. [Choose a CLI or override its settings](docs/reference.md#choose-the-agent).

A custom `polyship-agent-NAME` runs in the task worktree with no arguments. It reads a prompt on stdin, writes the final answer to stdout and diagnostics to stderr, and exits zero on success. Forward the environment to its tools. [Adapter contract and example](docs/reference.md#connect-another-cli)

</details>

Use `polyship history` to find a run across worktrees and `polyship logs <id>` to inspect it.
By default Polyship saves a local summary for 90 days. To keep detailed output for 7 days, run `polyship ship -o logs=full`. [Run logs and privacy](docs/reference.md#logs)

[Exit codes](docs/reference.md#exit-codes) · [Options and agent adapters](docs/reference.md) · [Detailed diagram](docs/how-it-works.svg) · [Measurements](measurements/REPORT.md) · [Known limits](.archcore/architecture/known-limits.doc.md)

[Contributing](CONTRIBUTING.md) · [MIT license](LICENSE)
