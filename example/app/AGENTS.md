## Shipping

- Work on a task branch in its own worktree. Never commit, merge or reset on `main`.
- Commit your changes and explain why in the commit message.
- Run `polyship ship` in the foreground from the clean worktree. Do not pipe it.
- Wait for exit 0 before reporting success. This merges locally. Do not push.
- On failure, report the exit code and the error. On exit 3, leave the rebase
  open and ask the owner to choose between the two behaviors.
