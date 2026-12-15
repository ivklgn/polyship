#!/usr/bin/env bash
# Run from a Polyship checkout. Only the temporary copy of app/ gets a Git history.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
demo=$(mktemp -d /tmp/polyship-demo.XXXXXX)
echo "Demo repository: $demo/app"

# Keep Git identity, Worktrunk settings and hook approvals local to the demo.
export PATH="$here/../bin:$PATH" HOME="$demo/home" XDG_CONFIG_HOME="$demo/home/.config"
mkdir -p "$XDG_CONFIG_HOME"
cp -R "$here/app" "$demo/app"
cd "$demo/app"
git init -q -b main
git config user.name "Demo"
git config user.email "demo@example.com"
git add .
git commit -qm "Start with Q for quit and a test for duplicate keys"

echo
echo "1. Test each shortcut on its own branch"
for task in print help preview; do
  key=P
  if [ "$task" = help ]; then key=H; fi
  git worktree add -q -b "$task" "$demo/$task" main
  (
    cd "$demo/$task"
    echo "$key $task" > "shortcuts/$task.txt"
    git add "shortcuts/$task.txt"
    git commit -qm "Bind $key to $task for keyboard users"
    sh test.sh
    echo "   $key  $task passed"
  )
done

echo
echo "2. Run polyship ship -o review=off in all three worktrees at once"
pids=()
for task in print help preview; do
  polyship ship -C "$demo/$task" -o review=off > "$demo/$task.log" 2>&1 &
  pids+=("$!")
done

# Only a failure from the duplicate-key test is an expected rejection.
blocked=0
i=0
for task in print help preview; do
  rc=0
  wait "${pids[$i]}" || rc=$?
  i=$((i + 1))
  if [ "$rc" = 0 ] && git merge-base --is-ancestor "$task" main; then
    echo "   $task merged (exit 0)"
  elif [ "$rc" = 1 ] && [ "$task" != help ] && grep -q 'Duplicate key P' "$demo/$task.log" && [ ! -e "shortcuts/$task.txt" ]; then
    echo "   $task blocked (exit 1) — P is already taken"
    blocked=$((blocked + 1))
  else
    cat "$demo/$task.log" >&2
    exit 1
  fi
done

echo
echo "3. Check the result on main"
[ "$blocked" = 1 ] && [ "$(git rev-list --count --merges main)" = 2 ] || {
  echo "Expected two merges and one blocked shortcut" >&2
  exit 1
}
sh test.sh
git log --first-parent --merges --reverse --format='   %s' main
echo
cat shortcuts/*.txt
echo "Tests passed on main. Inspect the worktrees and logs in $demo"
