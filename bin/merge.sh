#!/usr/bin/env bash
# Merge the current worktree's branch into the target branch, one session at a time.
# `wt merge` is safe under a race (git refuses a stale fast-forward) but not fair: every loser
# re-runs rebase and the whole test suite, and the slowest branch may never land. This lock makes
# merges serial: rebase → pre-merge hook → merge commit happen while nobody else moves the target.
# A rebase conflict leaves the rebase open in the worktree for the agent; fix it and run again.
#
# Exit 0: on the target (and on MERGE_PUSH's remote). 2: run by ship.sh's agent (SHIP_AGENT_RUN), no target branch, a merge commit with a change of its own, or (MERGE_PUSH) a local commit on the target the remote lacks. 5: the branch is on the target but its commits are not; the message says how to
# restore them. 1: MERGE_PREPARE failed. Anything else: wt merge's own exit code (conflict, red tests, a
# refused fast-forward), except that a 5 from wt (a pre-merge hook's code: pytest exits 5 when it collects no
# tests) becomes 1, so 5 always means lost commits. Arguments go to wt merge as flags; the target is MERGE_TARGET.
#
#   MERGE_PREPARE="pnpm install --frozen-lockfile --prefer-offline"   sh command run under the lock before the
#                                     merge, for worktrees that skipped the wt post-start hook (Codex, `git worktree add`)
#   MERGE_PUSH=origin                 publish the target on this remote: take its target first, push each merge,
#                                     land only what it took (default: local only, nothing fetched or pushed)
#   MERGE_TESTED=<commit>             set by ship.sh only: the commit its gate, the pre-merge hook, passed. While HEAD
#                                     is that commit, the target is in it and the tree is clean, the hook is not run again.
#   MERGE_TARGET, MERGE_EVENTS        see lib.sh
set -euo pipefail
ps_here=$(cd "$(dirname "$0")" && pwd)
. "$ps_here/lib.sh"
. "$ps_here/logs.sh"
# ship.sh merges when its agent is done; a merge by the agent itself would pass the fence as a recorded move (R8c).
# The marker names the repository, so the agent's children merge elsewhere: a test suite, the lab's stands (R8d).
[ "${SHIP_AGENT_RUN:-}" != "$(git rev-parse --path-format=absolute --git-common-dir)" ] || { echo "merge: refused: run by ship.sh's agent; ship.sh merges this branch when the agent is done" >&2; exit 2; }
log_begin merge
log_capture merge
ps_pending_owned=
finish_merge() {
  local code=$?
  log_wait ""
  if [ -n "${ps_pending_owned:-}" ]; then rm -f "$ps_pending"; fi
  exec 9>&-
  [ -z "$ps_command" ] || log_event report
  log_finish "$code"
}
trap finish_merge EXIT
# The lock is flock(2) on fd 9, held by this shell: the kernel drops it when the shell exits by any
# means, SIGKILL included, so there is no stale lock, no pid to trust and no takeover race (lab/lock.sh).
# The file's text only names the holder for the waiting message.
ps_lock="$(git rev-parse --git-common-dir)/wt-merge.lock"
exec 9>>"$ps_lock"
log_event lock.wait
ps_waited=0
ev lock-wait
if ! perl -MFcntl=:flock -e 'open(my $f, ">&=9") or die "fd 9: $!"; exit(flock($f, LOCK_EX | LOCK_NB) ? 0 : 1)'; then
  echo "merge: waiting for the merge lock, held by: $(cat "$ps_lock" 2>/dev/null)" >&2
  ps_waited=1
  ps_wait_start=$SECONDS
  log_wait "merge: waiting for the merge lock"
  perl -MFcntl=:flock -e 'open(my $f, ">&=9") or die "fd 9: $!"; flock($f, LOCK_EX) or die "flock: $!"' 3>&- 4>&- 5>&- 7>&-
  echo "merge: got the merge lock after $((SECONDS - ps_wait_start)) s" >&2   # the queue's share of a slow ship, in the log
fi
printf 'pid %s, worktree %s, since %s\n' $$ "$PWD" "$(date '+%F %T')" > "$ps_lock"
ev lock-taken
log_wait "merge: holding the merge lock"
log_event lock.acquired "$ps_waited"

# A wt merge killed between moving the target and syncing the target's checkout leaves that checkout's index
# at an older target: every later merge touching those paths is refused ("conflicting uncommitted changes"),
# and a commit made there would revert the merged work (lab/recover.sh R2). Under the lock
# nobody else is syncing it, so finish that sync: only when the index is exactly a recent target, which
# no human edit produces; real uncommitted work is left alone.
ps_target_dir=$(target_checkout)
# A git command killed while it held an index.lock leaves the file behind, and every later git command in that
# checkout fails "index.lock: File exists" (lab/recover.sh R5; lab/race.sh N=10 ship seed 3017: a session stuck for
# 12 tries). Here: this worktree and the target's checkout, which wt merge writes. Older than MERGE_STALE_INDEX_LOCK
# seconds (60): left by a killed command, removed. Younger: a command may still be running there; stop and say so.
# The same for the target's ref lock and packed-refs.lock: a merge killed while git moved the target leaves
# refs/heads/<target>.lock, and every later merge fails "cannot lock ref": the queue never moves again (R7).
ps_git_common=$(git rev-parse --path-format=absolute --git-common-dir)
for ps_file in "$(git rev-parse --absolute-git-dir)/index.lock" ${ps_target_dir:+"$(git -C "$ps_target_dir" rev-parse --absolute-git-dir)/index.lock"} \
         "$ps_git_common/refs/heads/$ps_target.lock" "$ps_git_common/packed-refs.lock"; do
  [ -f "$ps_file" ] || continue
  if [ "$(perl -e 'print int(time - (stat shift)[9])' "$ps_file")" -ge "${MERGE_STALE_INDEX_LOCK:-60}" ]; then
    rm -f "$ps_file"; echo "merge: removed $ps_file, left by a killed git command" >&2
    case $ps_file in *index.lock) ev index-lock-removed ;; *) ev ref-lock-removed ;; esac
  else
    echo "merge: $ps_file exists: a git command is running there, or one was killed less than ${MERGE_STALE_INDEX_LOCK:-60}s ago; retry later" >&2
    ev merge-done '"rc":1'; exit 1
  fi
done
if [ -n "$ps_target_dir" ] && ! git -C "$ps_target_dir" diff --cached --quiet "$ps_target" 2>/dev/null; then
  ps_index_tree=$(git -C "$ps_target_dir" write-tree 2>/dev/null || true)
  for ps_offset in 1 2 3 4 5 6 7 8; do
    ps_commit=$(git rev-parse -q --verify "$ps_target@{$ps_offset}") || break
    [ "$(git rev-parse "$ps_commit^{tree}")" = "$ps_index_tree" ] || continue
    # a forward move only: after an owner's `git reset --soft` the index also equals a recent target, but the target went back
    git merge-base --is-ancestor "$ps_commit" "$ps_target" || continue
    git -C "$ps_target_dir" read-tree -m -u "$ps_commit" "$ps_target" && { echo "merge: synced $ps_target_dir to $ps_target, left behind by an interrupted merge" >&2; ev target-resynced; }
    break
  done
fi

refuse_edited_merges
record_tip
# Hooks must not inherit the log streams, stop signal, run lock or merge lock (lab/lock.sh T6).
# ponytail: wt runs hooks in their own process group, so a SIGKILL of this merge leaves its pre-merge suite running
# next to the next holder's (lab/race.sh, overlap-orphan); main stays safe, the cost is two suites at once.
if [ -n "${MERGE_PREPARE:-}" ]; then
  log_wait "merge: waiting for preparation"
  sh -c "$MERGE_PREPARE" 3>&- 4>&- 5>&- 7>&- 9>&- || { echo "merge: MERGE_PREPARE failed: $MERGE_PREPARE" >&2; ev merge-done '"rc":1'; exit 1; }
fi
ps_moves="$ps_git_common/wt-merge.moves"
# A merge.sh SIGKILLed after wt merge moved the target and before it wrote the move (and pushed it) leaves a move no
# fence knows; with MERGE_PUSH every later merge then stopped with 2 (R19i, lab/race.sh PUSH=1). Before wt merge the
# target and the branch are written to wt-merge.pending; that move is a merge commit on top of the target whose second
# parent is that branch's tip. The shape alone is not enough: an owner's own merge commit has it too (R19k).
ps_pending="$ps_git_common/wt-merge.pending"
if [ -f "$ps_pending" ]; then
  read -r ps_pending_base ps_pending_branch < "$ps_pending" || true; ps_pending_tip=$(git rev-parse "$ps_target")
  if [ -n "${ps_pending_branch:-}" ] && [ "$ps_pending_tip" != "$ps_pending_base" ] && [ "$(git rev-parse -q --verify "$ps_pending_tip^1")" = "$ps_pending_base" ] &&
     [ "$(git rev-parse -q --verify "$ps_pending_tip^2")" = "$(git rev-parse -q --verify "refs/heads/$ps_pending_branch")" ] && ! by_merges "$ps_pending_base" "$ps_pending_tip"; then
    printf '%s %s\n' "$ps_pending_base" "$ps_pending_tip" >> "$ps_moves"; echo "merge: recorded the move of a merge that was killed before it could ($ps_pending_base..$ps_pending_tip)" >&2; ev pending-recorded
  fi
  rm -f "$ps_pending"
fi
ps_pending_owned=1   # every exit but a kill: a pending record outlives only a killed merge.sh
# MERGE_PUSH=<remote>: the target is published there, and new worktrees start from <remote>/<target>. Under the lock the
# target first takes what the remote has, and a merge counts only once the remote took it: a rejected push (another
# machine pushed meanwhile) puts the target back and merges again on top (R19c); any other refusal puts it back, exit 1
# (R19f). A local commit on the target that no merge.sh made is the owner's: never published here, exit 2 (R19d).
ps_remote_ref=${MERGE_PUSH:+refs/remotes/$MERGE_PUSH/$ps_target}
fetch_target() {
  log_wait "merge: waiting for git fetch"
  GIT_TERMINAL_PROMPT=0 git fetch -q "$MERGE_PUSH" "+refs/heads/$ps_target:$ps_remote_ref" 3>&- 4>&- 5>&- 7>&- 9>&- ||
  { echo "merge: git fetch $MERGE_PUSH $ps_target failed (offline, no rights?); nothing merged" >&2; ev merge-done '"rc":1'; exit 1; }; }
push_target() {
  log_wait "merge: waiting for git push"
  GIT_TERMINAL_PROMPT=0 git push -q "$MERGE_PUSH" "$1:refs/heads/$ps_target" 3>&- 4>&- 5>&- 7>&- 9>&-
}
move_target() { # <to>: the target and its checkout to <to>, recorded as a move like a merge's (ship.sh's fence, R8)
  local from; from=$(git rev-parse "$ps_target")
  if [ -n "$ps_target_dir" ]; then
    git -C "$ps_target_dir" reset -q --keep "$1" 3>&- 4>&- 5>&- 7>&- 9>&-
  else
    git update-ref "refs/heads/$ps_target" "$1" "$from" 3>&- 4>&- 5>&- 7>&- 9>&-
  fi ||
    { echo "merge: cannot move $ps_target to $1 in $ps_target_dir (uncommitted changes there in the way?)" >&2; ev merge-done '"rc":1'; exit 1; }
  printf '%s %s\n' "$from" "$1" >> "$ps_moves"
}
sync_remote() {
  fetch_target
  local r l; r=$(git rev-parse "$ps_remote_ref"); l=$(git rev-parse "$ps_target")
  [ "$r" != "$l" ] || return 0
  if git merge-base --is-ancestor "$l" "$r"; then move_target "$r"; echo "merge: $ps_target taken from $MERGE_PUSH ($l..$r)" >&2; ev target-pulled
  # ahead only by recorded merges: a kill came between a fast-forward and its push (R19e)
  elif git merge-base --is-ancestor "$r" "$l" && by_merges "$r" "$l"; then
    push_target "$l" || { echo "merge: $ps_target has merges $MERGE_PUSH lacks, and pushing them failed; nothing merged" >&2; ev merge-done '"rc":1'; exit 1; }
    echo "merge: pushed merges of $ps_target that an interrupted merge left unpushed" >&2; ev target-pushed
  else
    echo "merge: $ps_target has commits that $MERGE_PUSH/$ps_target lacks and no merge.sh made (an owner's local commit, or the two diverged): push or drop them by hand, then merge again" >&2
    ev merge-done '"rc":2'; exit 2
  fi
}
for ps_try in 1 2 3 4 5; do
  [ -z "${MERGE_PUSH:-}" ] || sync_remote
  # --no-squash: a squash replaces the commit messages with "Squash commits from <branch>" and a list of
  # subjects, and the intent written into the bodies never reaches the target. --no-ff: the rebased branch comes in
  # under a merge commit whose tree the pre-merge hook tested, so every first-parent commit of the target is green; a
  # red commit inside the branch, fixed by a later one, stays on the second parent (seen with real agents: lab/swarm.sh).
  ps_base=$(git rev-parse "$ps_target"); echo "$ps_base $(git symbolic-ref -q --short HEAD)" > "$ps_pending"
  # ship.sh's gate is the pre-merge hook, run before the queue. When HEAD is still the commit it passed, the hook
  # under the lock would test the same tree again (an adopter, 2026-12-04: a 2 min 39 s gate twice per ship). For
  # that commit wt merge runs without hooks and may only land HEAD as it is: --no-rebase refuses a target that is not
  # in HEAD, also one that moves after this line (R23c, R23e), --no-commit refuses an uncommitted change (R23f). So
  # the merge commit's tree is the tested commit's tree, or nothing lands and the ordinary merge below rebases,
  # commits and tests as before.
  ps_rc=1; ps_skipped=
  log_wait "merge: waiting for wt merge"
  if [ -n "${MERGE_TESTED:-}" ] && [ "$MERGE_TESTED" = "$(git rev-parse HEAD)" ]; then
    ps_rc=0; wt merge --yes --no-remove --no-squash --no-ff --no-hooks --no-commit --no-rebase "$ps_target" "$@" 3>&- 4>&- 5>&- 7>&- 9>&- || ps_rc=$?
    if [ $ps_rc = 0 ]; then ps_skipped=1; echo "merge: the pre-merge hook passed on this commit before the queue; not run again" >&2; ev hook-skipped; log_event gate.reused
    else echo "merge: not the tree the gate passed any more (the target moved, or the worktree has changes); merging with the hook" >&2; fi
  fi
  if [ -z "$ps_skipped" ]; then
    if [ -n "$ps_run" ]; then
      log_event gate.request "$ps_base" "$(git rev-parse HEAD 3>&- 4>&- 5>&- 7>&- 9>&-)" "$ps_try" "${POLYSHIP_ROUND:-1}" "${SHIP_TEST:+yes}"
    fi
    ps_rc=0; wt merge --yes --no-remove --no-squash --no-ff "$ps_target" "$@" 3>&- 4>&- 5>&- 7>&- 9>&- || ps_rc=$?
    log_event gate.return "$ps_rc"
  fi
  # --no-hooks drops the adopter's post-merge hook with the pre-merge one: run it as wt merge does, in the target's
  # checkout and in the background. shortcut: {{ branch }}, {{ commit }} and {{ worktree_path }} name the target there,
  # not the merged branch (wt hook takes no override for them); upgrade when wt can skip one hook type.
  [ -z "$ps_skipped" ] || wt ${ps_target_dir:+-C "$ps_target_dir"} hook post-merge --yes "--target=$ps_target" 3>&- 4>&- 5>&- 7>&- 9>&- >&2 || echo "merge: the post-merge hook did not start (the merge is done)" >&2
  [ $ps_rc != 5 ] || ps_rc=1
  if [ $ps_rc = 0 ]; then landed || ps_rc=$?; fi
  # Every move of the target made here, under the lock, as "<from> <to>": ship.sh lets a move through its fence only
  # when the whole chain from the target it saw to the current one is in this file (R8). An agent could forge a line;
  # the fence is against mistakes, not against an adversary. Only this merge's own move: the target now a merge commit
  # of the target read before wt merge and this branch's tip. A move someone else made while this merge ran is not a
  # merge: its fast-forward refused (R8b), or a commit slipped in before the rebase (R8e), which makes the merge's first
  # parent another commit. How many commits the branch brings is not checked: a conflict agent adds its own (R8f).
  # Grows a line per merge; trim if it ever matters.
  ps_tip=$(git rev-parse "$ps_target")
  own_move() { [ "$ps_tip" != "$ps_base" ] && [ "$(git rev-parse -q --verify "$ps_tip^1")" = "$ps_base" ] &&
    [ "$(git rev-parse -q --verify "$ps_tip^2")" = "$(git rev-parse HEAD)" ]; }
  ps_own=0; ! own_move || { ps_own=1; printf '%s %s\n' "$ps_base" "$ps_tip" >> "$ps_moves"; }
  # a merge that moved the target is pushed even when it ends 5 (a recorded commit lost): left unpushed, the target
  # would differ from the remote's and every next merge would stop with 2 (R19h)
  [ -n "${MERGE_PUSH:-}" ] && [ $ps_own = 1 ] && { [ $ps_rc = 0 ] || [ $ps_rc = 5 ]; } || break
  push_target "$ps_tip" && { ev target-pushed; break; }
  # not on the remote, so not merged: the target and its checkout go back; the branch keeps its rebased commits
  [ $ps_rc = 5 ] && { echo "merge: the push failed too; the next merge.sh pushes this merge (it is recorded)" >&2; break; }
  ps_remote_before=$(git rev-parse "$ps_remote_ref"); fetch_target; move_target "$ps_base"; record_tip
  if [ "$(git rev-parse "$ps_remote_ref")" = "$ps_remote_before" ]; then
    echo "merge: $MERGE_PUSH refused the push of $ps_target (see above); $ps_target is back at $ps_base, nothing merged" >&2; ps_rc=1; break
  fi
  log_event push.rejected; ev push-rejected; ps_rc=1
  [ $ps_try = 5 ] && { echo "merge: $MERGE_PUSH/$ps_target moved during each of 5 tries; nothing merged, run it again" >&2; break; }
  echo "merge: $MERGE_PUSH/$ps_target moved while this merge ran; merging again on top (try $ps_try)" >&2
done
rm -f "$ps_pending"
ev merge-done "\"rc\":$ps_rc"
exit $ps_rc
