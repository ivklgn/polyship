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
