# Three branches pass. Only two can merge.

You add two files to a [tiny keyboard shortcut app](app/). Three agents then try to add commands. Two pick the same key. [Run the demo ↓](#run-it-without-an-agent)

## What you commit once

The app already has a Quit shortcut and a test that checks for duplicate keys.

```text
app/
├── .config/wt.toml     ← add
├── AGENTS.md           ← add
├── shortcuts/quit.txt  ← existing
└── test.sh             ← existing
```

**[.config/wt.toml](app/.config/wt.toml)** gives Worktrunk the test command. This app needs no dependencies. If yours does, add a [post-start hook](../docs/reference.md#project-hooks).

```toml
[pre-merge]
test = "sh test.sh"
```

**[AGENTS.md](app/AGENTS.md)** tells the agent that wrote the code to run `polyship ship`. If the reviewer finds an issue, the same agent fixes it, commits and tries again. For Claude Code put the same section in `CLAUDE.md`. Append it if the file already exists. If the project requires a [specific reviewer](../docs/reference.md#choose-the-agent), include it in the command. Otherwise the template lets each developer choose.

The CLI lives on the machine. There is no `polyship/` directory, copied merge script or CI workflow in the app. Logs and locks stay in Git's metadata. By default nothing is pushed.

## What each agent does

Each agent adds a file under `shortcuts/`, commits in its own worktree and runs `polyship ship`. All three branches pass in isolation. Here is one possible run.

| New file | Contents | Result |
| --- | --- | --- |
| `print.txt` | `P print` | Merged (0) |
| `help.txt` | `H help` | Merged (0) |
| `preview.txt` | `P preview` | Blocked (1) |

Git sees no conflict. After Print merges, Polyship rebases Preview onto the new `main`. The [test](app/test.sh) runs again and finds two commands bound to **P**. Preview stays in its worktree for a fix. If Preview gets there first, Print is blocked instead.

## Run it without an agent

From a Polyship checkout on macOS or Linux with Bash, Git 2.40+, Perl and [Worktrunk](https://worktrunk.dev) 0.80+:

```sh
./example/demo.sh
```

The [script](demo.sh) copies the app into a new directory under `/tmp`, creates three worktrees and runs this checkout's CLI in each at once. It skips review with `-o review=off`. No API key, Polyship installation or remote required.

One possible result, in merge order:

```text
Merge branch 'help' into main
Merge branch 'print' into main

H help
P print
Q quit
```

The demo succeeds only when **two branches merge, the duplicate fails and the tests pass on main**. The blocked branch's exit 1 is expected.

### What changes with review on?

Suppose the task says “Use V for Preview” but the agent assigned P. A reviewer can catch this before the tests run.

```text
ship: REVIEW FIX: shortcuts/preview.txt uses P. The task calls for V.
ship: fix the findings in this worktree and commit the changes.
ship: then repeat the same ship command. Stop if no progress or permission is denied.
```

That is exit 6. The original agent checks the task, changes the file to `V preview`, commits and repeats `polyship ship`. If both tasks explicitly require P, the owner must choose (exit 3).

## Inspect or fix the blocked branch

The demo prints the path to its temporary `app`. Open that directory and run:

```sh
git log --first-parent --oneline
git worktree list
cat shortcuts/*.txt
```

From the **temporary app**, give the blocked command a free key. This optional step needs Polyship [on your PATH](../README.md#quick-start).

```sh
if [ -f shortcuts/print.txt ]; then
  cd ../preview
  echo "V preview" > shortcuts/preview.txt
else
  cd ../print
  echo "R print" > shortcuts/print.txt
fi
git commit -am "Give each command its own shortcut"
polyship ship -o review=off
```

The demo leaves the temporary directory in place for inspection. Delete that directory when you are done.

[Set up your project](../INSTALL.md) · [Exit codes and logs](../docs/reference.md#exit-codes)
