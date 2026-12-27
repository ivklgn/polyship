# Set up Polyship in a project

For a coding agent working in the **project that will use Polyship**. Install the CLI on the machine, commit the project's hooks and agent instructions, then verify the setup with a local test merge. [See the example project](example/app/).

Work in order. Stop on a failed check and report the command and error. Respect the project's rules for commits and approvals. Never copy Polyship scripts into the project.

## 1. Inspect the project

- Check `git status`, existing agent instructions, `.config/wt.toml`, lockfiles and CI. Preserve existing hooks and instructions. Keep unrelated changes out of the setup commit.
- Find the target branch, the install command for a fresh worktree and the test command that must pass before a merge. Prefer the commands CI actually uses.
- Check the project's shipping command and instructions for a required reviewer. Keep that choice even if only one CLI is installed locally. If the required CLI or adapter is missing, report it and stop. Never silently switch providers.
- Ordinary reviews need no plugin. Keep `review_how` for instructions. If the project requires a named skill, add `-o review_skill=NAME` to the shared command. Check that the selected CLI supports [verified review](docs/reference.md#review-requirements) through the built-in Claude adapter or a trusted project adapter. Stop if it cannot verify the call. Do not install skills or change CLI permissions.
- Check which supported CLIs are executable on `PATH` where shipping runs (`agy`, `claude`, `codex`, `copilot`, `gemini`, `grok`, `opencode`, `zcode`). If the project leaves the choice open, respect the user's preference for this project. Otherwise let Polyship use a sole CLI, ask which one to use if there are several, or ask for a CLI or adapter if none is available. Do not install a provider or disable review to finish setup.
- Check which provider the CLI will use and whether the project allows sending code there. A CLI can use a remote model even without a login. Keep the CLI's permissions and sandbox. If access is denied, report the failed action without elevating privileges.
- Keep merges local unless the owner requests pushes. If new worktrees start from `origin/main`, explain that they will miss local merges until someone pushes.

## 2. Install once per machine

Check for Bash 3.2+, Perl, Git 2.40+ and [Worktrunk](https://worktrunk.dev) 0.80+ on macOS or Linux.

```sh
bash --version
perl -v
git --version
wt --version
```

If Worktrunk is missing, install it with Homebrew:

```sh
brew install worktrunk
wt config shell install
```

Install or update Polyship. Download the installer first so a failed download stops the command.
The installer verifies the archive checksum before unpacking it. If the machine uses
[custom paths](docs/reference.md#installation), preserve them and adjust PATH below.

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

For a specific release or rollback, replace `sh "$installer"` with e.g. `POLYSHIP_VERSION=v0.6.1 sh "$installer"`.
Without a pin, compare the version to the [latest release](https://github.com/ivklgn/polyship/releases/latest).
If needed, add the export line to your shell startup file (`~/.zshrc` for zsh or `~/.bashrc` for interactive Bash).
Check `command -v polyship` in the environment the agent uses.

Check that the installed version matches the installer output. Version 0.4.0 bypasses permission prompts and lacks the exit 6 workflow. If you have that version, stop before running an agent and report the mismatch.

Run `polyship check` after installation or an update. The recovery tests use temporary repositories and can take several minutes. Wait for exit 0 and check for any `FAIL` lines. The tests intentionally kill some processes.

Updating affects all projects using this command. It does not change the hooks or agent instructions.
For existing projects, compare the steps below with the current setup. Preserve project-specific options
and update the command in one place if a script owns it. Only commit actual changes.

## 3. Configure the tests

Add the project's commands to `.config/wt.toml`. Adapt this npm example:

```toml
[post-start]
deps = "npm ci"

[pre-merge]
test = "npm test"
```

Omit `[post-start]` if no setup is needed. For worktrees created without Worktrunk, put required setup **before** the test in `[pre-merge]`, for example `deps = "[ -d node_modules ] || npm ci"`. Never leave the test hook empty.

Review all project hooks before approving them. Confirm that the expected commands appear under `APPROVED`.

```sh
wt config approvals add --yes
wt config approvals list
```

## 4. Tell the agents how to ship

Append or update this section in the instructions the project's agents read (`AGENTS.md`, `CLAUDE.md`, or both). Substitute the actual target for `main`.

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

Choose what belongs in the shared instructions.

- **Shared reviewer.** Put the actual option (for example, `-o agent=codex`) in the project command, even on machines with one CLI. If a script already holds the command, update it once and reference it in the instructions.
- **Individual choice.** Keep the multiple-CLI instruction above. Leave personal choices out of shared files. Show the user their exact command with the chosen option in the setup report.

| When | Add to `polyship ship` |
| --- | --- |
| The target differs from Worktrunk's default or it cannot infer one | `-o target=develop` (use the actual branch) |
| The owner wants direct pushes | `-o push=origin` and update the local-only instruction |
| The project has a review checklist | `-o review_how='against docs/review-checklist.md'` |
| A named review skill is mandatory | `-o review_skill=team:review` with a compatible reviewer |
| Another stage already reviewed the branch | `-o review=off` (also omit `-o agent` to avoid all reviewer calls) |

Leave model and effort to the CLI unless the owner requests overrides. Its settings determine cost. Run `polyship config` with the same options and check that each override shows `flag`. This prints settings without starting the agent or verifying access.

Commit only the hooks, instructions and any change to the existing shipping command. Verify the commit and a clean working tree before creating the test worktree.

## 5. Verify with a local merge

Run from the project root after the setup commit. The temporary target starts at that commit. Check that the two branch names below are unused. Run each command only if the previous one succeeded.

```sh
project=$(git rev-parse --show-toplevel)
start=$(git rev-parse HEAD)
git branch polyship-smoke-target "$start"
wt switch --create polyship-smoke --base polyship-smoke-target --no-cd
smoke=$(git worktree list --porcelain | awk '/^worktree /{w=substr($0,10)} $0=="branch refs/heads/polyship-smoke"{print w; exit}')
test -n "$smoke" && cd "$smoke"
```

Confirm that `git branch --show-current` prints `polyship-smoke`. Wait for any setup hooks to finish. Use the command below exactly as written, without adding a push option.

```sh
echo "polyship smoke $(date +%s)" > .polyship-smoke
git add .polyship-smoke
git commit -qm "chore: polyship smoke test, delete after the check"
polyship ship -o target=polyship-smoke-target -o review=off
```

Wait for exit 0. Look for `ship: tests before the queue` and `ship: polyship-smoke is on polyship-smoke-target` in the output. A timing line can follow. Check that the second parent is the smoke commit and the first parent is the starting commit.

```sh
git log -1 --format=%s polyship-smoke-target^2
test "$(git rev-parse polyship-smoke-target^1)" = "$start"
```

This checks the test hook and local merge. It skips agent review and remote pushes. It does not verify reviewer access. The agent doing the task needs permission to commit and continue a rebase. On failure, keep the worktree for diagnosis and see [exit codes and logs](docs/reference.md#exit-codes).

## 6. Clean up and report

Remove only the temporary worktree and branches you created. Check that the worktree is clean first.

```sh
git status --short
cd "$project"
wt remove -D polyship-smoke --foreground
git branch -D polyship-smoke-target
git worktree list
git branch --list 'polyship-smoke*'
test "$(git rev-parse HEAD)" = "$start"
```

Verify both temporary branches are gone and the original branch has not moved. Report the files and setup commit, inferred commands, CLI version, reviewer and any explicit overrides, exact ship command, push behavior, and results of `polyship check` and the smoke test.
