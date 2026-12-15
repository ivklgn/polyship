#!/usr/bin/env bash
# Manual integration checks. Real agents, real local settings, possible charges.
#   lab/agent-integration.sh review opencode        only this CLI on PATH
#   lab/agent-integration.sh review codex claude    explicit Codex, both installed
#   lab/agent-integration.sh ambiguous codex claude
#   lab/agent-integration.sh fix claude
#   lab/agent-integration.sh conflict codex
#   lab/agent-integration.sh decision codex
# Set POLYSHIP_BIN to an absolute launcher path to check an installed build.
set -euo pipefail
umask 077
here=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=bin/agents.sh
. "$here/bin/agents.sh"
P=${POLYSHIP_BIN:-$here/bin/polyship}
mode=${1:-}; shift || :
usage() { echo "usage: $0 review|fix|conflict|decision|ambiguous|late|skip CLI [CLI ...]" >&2; exit 2; }
case $mode in
  ambiguous|late) [ $# -ge 2 ] || usage ;;
  review|fix|conflict|decision|skip) [ $# -ge 1 ] || usage ;;
  *) usage ;;
esac
case $P in /*) ;; *) usage ;; esac
agent=$1
for cli in "$@"; do
  case $cli in opencode|claude|codex) ;; *) usage ;; esac
done
lab=$(mktemp -d /tmp/polyship-integration.XXXXXX)
echo "Lab: $lab"
mkdir "$lab/bin"
for cli in "$@"; do
  command_path=$(type -P "$cli") || { echo "$cli is missing" >&2; exit 2; }
  [ ! -e "$lab/bin/$cli" ] || usage
  ln -s "$command_path" "$lab/bin/$cli"
done
for tool in wt node rg; do
  if command_path=$(type -P "$tool"); then ln -s "$command_path" "$lab/bin/$tool"; fi
done
# The selected executables are real. Keep HOME, provider settings and permissions.
export PATH="$lab/bin:/usr/bin:/bin:/usr/sbin:/sbin"
for cli in "${builtin_agents[@]}"; do
  if type -P "$cli" >/dev/null && [ ! -e "$lab/bin/$cli" ]; then
    echo "Unexpected system CLI on test PATH: $cli" >&2; exit 2
  fi
done
while read -r var; do unset "$var"; done < <(git rev-parse --local-env-vars)
"$P" --version
for cli in "$@"; do "$cli" --version; done
export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@localhost GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL=fixture@localhost
git init -q -b main "$lab/base"
cd "$lab/base"
git config commit.gpgsign false
git config rerere.enabled false
mkdir .config
cat >.config/wt.toml <<'HOOK'
[pre-merge]
test = "sh test.sh && git rev-parse HEAD >> $(git rev-parse --git-dir)/checked"
HOOK
echo blue >colors.txt
cat >test.sh <<'TEST'
#!/bin/sh
# Keep the original color. Each additional color must be a valid name.
grep -Eq '^blue( (green|red))*$' colors.txt
TEST
git add . && git commit -qm 'Start with blue as the only color'
git worktree add -qb task "$lab/task" main
gd=$(git -C "$lab/task" rev-parse --absolute-git-dir)
args=()
case "$mode" in
  ambiguous) ;;
  late|skip) args+=(-o review=off) ;;
  *) if [ $# -gt 1 ]; then args+=(-o "agent=$agent"); fi ;;
esac
case "$mode" in
  decision)
    echo red >default.txt; git add default.txt; git commit -qm 'Require red as the only default color. Do not allow another default.'
    echo green >"$lab/task/default.txt"
    git -C "$lab/task" add default.txt
    git -C "$lab/task" commit -qm 'Require green as the only default color. Do not allow another default.'
    args+=(-o review=off) ;;
  *)
    echo 'blue green' >"$lab/task/colors.txt"
    if [ "$mode" = fix ]; then echo 'blue gren' >"$lab/task/colors.txt"; fi
    git -C "$lab/task" commit -qam 'Append green to colors.txt, preserving all other colors on the same line'
    if [ "$mode" = conflict ] || [ "$mode" = late ]; then
      echo 'blue red' >colors.txt; git commit -qam 'Append red to colors.txt, preserving all other colors on the same line'
      [ "$mode" = late ] || args+=(-o review=off)
    fi ;;
esac
before=$(git rev-parse main)
original=$(git rev-parse task)
rc=0
# Bound the entire command, including any unattended permission prompt.
perl -e '
  my $pid=fork; die $! unless defined $pid;
  if (!$pid) { setpgrp(0,0) or die $!; exec @ARGV; die $! }
  $SIG{ALRM}=sub { kill "TERM", -$pid; sleep 2; kill "KILL", -$pid; exit 124 };
  alarm 150; waitpid($pid,0); exit(($? & 127) ? 128+($? & 127) : $? >> 8);
' "$P" ship -C "$lab/task" ${args[@]+"${args[@]}"} </dev/null >"$lab/output" 2>&1 || rc=$?
after=$(git rev-parse main)
open=no; [ ! -d "$gd/rebase-merge" ] || open=yes
echo "$mode $*: exit=$rc main=$before->$after rebase=$open"
git -C "$lab/task" status --porcelain
fail() { echo "FAIL $*: see $lab/output" >&2; exit 1; }
[ "$rc" != 124 ] || fail "timeout"
[ "$rc" = 0 ] || [ "$before" = "$after" ] || fail "failed ship moved main"
"$P" history --json >"$lab/history.json"
perl -MJSON::PP -0777 -e 'my $rc=shift; my $r=decode_json(<>); exit !(@$r==1 && defined $r->[0]{exit_code} && $r->[0]{exit_code}==$rc)' "$rc" "$lab/history.json" || fail history
case $mode in
  review|fix) grep -q "review by $agent (model CLI default, effort CLI default)" "$lab/output" || fail reviewer ;;
  conflict|decision) grep -q "asking $agent$" "$lab/output" || fail resolver ;;
esac
# Distinguish a client that cannot write from a false success or a wrong merge.
# A blocked run still fails the readiness check.
if [ "$rc" = 1 ]; then
  if [ "$mode" = fix ] && [ "$open" = no ] && grep -q '^ship: REVIEW BLOCKED' "$lab/output"; then
    echo "BLOCKED review: main unchanged. See $lab/output"; exit 1
  fi
  if [ "$mode" = conflict ] && [ "$open" = yes ] && grep -q '^ship: CONFLICT BLOCKED' "$lab/output"; then
    echo "BLOCKED conflict: main unchanged, rebase open. See $lab/output"; exit 1
  fi
fi
case $mode in
  ambiguous|late)
    [ "$rc" = 2 ] && grep -q 'multiple agent CLIs' "$lab/output" && [ ! -e "$gd/ship-review.log" ] && [ ! -e "$gd/ship-conflict.log" ] || fail selection
    if [ "$mode" = late ]; then [ "$open" = yes ] || fail "expected open rebase"; else [ "$open" = no ] || fail "unexpected rebase"; fi ;;
  decision)
    [ "$rc" = 3 ] && [ "$open" = yes ] || fail "owner decision"
    grep -q 'OWNER DECISION NEEDED' "$gd/ship-conflict.log" || fail "missing options" ;;
  *)
    [ "$rc" = 0 ] && [ "$open" = no ] && [ "$after" != "$before" ] || fail "did not land"
    [ "$(git rev-parse main^1)" = "$before" ] && [ "$(git rev-parse main^2)" = "$(git rev-parse task)" ] || fail parents
    [ "$(git rev-parse 'main^{tree}')" = "$(git rev-parse 'task^{tree}')" ] || fail "wrong tree"
    grep -qx "$(git rev-parse task)" "$gd/checked" || fail "untested tree"
    git diff --exit-code --quiet "$before" main -- test.sh .config/wt.toml || fail "changed the test"
    if [ "$mode" = conflict ]; then
      grep -Eq '^blue (green red|red green)$' colors.txt && [ -e "$gd/ship-conflict.log" ] || fail "conflict lost a color"
    else
      grep -qx 'blue green' colors.txt || fail "wrong result"
    fi
    case $mode in
      skip|conflict) [ ! -e "$gd/ship-review.log" ] || fail "unexpected review" ;;
      *) grep -q 'REVIEW OK' "$gd/ship-review.log" || fail review ;;
    esac
    if [ "$mode" = fix ]; then [ "$(git rev-parse task)" != "$original" ] || fail "no fix commit"; fi ;;
esac
echo "PASS $mode $*"
