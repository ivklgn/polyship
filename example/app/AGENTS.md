## Shipping

- Work in a task worktree. Never commit, merge or reset on `main`.
- Commit your changes and explain why in the commit message.
- Run `polyship ship` in the foreground from the clean worktree. Do not pipe it.
- Exit 0 means merged locally. Only then report success. Do not push.
- Exit 6 means you have work to do. For `REVIEW FIX`, verify the finding,
  fix it and commit. For `CONFLICT FIX`, read both commits and resolve the files.
  If the whole commit is already on the target, verify it and follow Polyship's
  duplicate instructions before continuing. Stage the files and run
  `GIT_EDITOR=true git rebase --continue` until done. Repeat the same ship
  command. Stop if you make no progress.
- On exit 3 or incompatible requirements, ask the owner to choose. Leave any
  rebase open. For other errors, report the code and reason. Never raise permissions.
