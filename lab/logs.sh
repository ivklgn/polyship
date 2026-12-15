#!/usr/bin/env bash
# The public interface in disposable repositories. A real wt hook makes the
# target move once, while the branch is still passing its first check.
set -euo pipefail
P=$(cd "$(dirname "$0")/../bin" && pwd)/polyship
lab=$(mktemp -d /tmp/polyship-logs.XXXXXX)
trap 'touch "$lab/go"; wait || :; rm -rf "$lab"' EXIT
repo="$lab/with space"
git init -q -b main "$repo"
cd "$repo"
mkdir .config
echo '[pre-merge]
test = "bash check.sh"' > .config/wt.toml
cat >check.sh <<'HOOK'
echo gate-marker
echo run >> "$ROOT/calls"
if [ -f "$ROOT/move" ]; then
  rm "$ROOT/move"
  git -C "$ROOT/with space" commit --allow-empty -qm advance
fi
HOOK
export ROOT=$lab
git add check.sh .config/wt.toml; git commit -qm init
new_branch() {
  git worktree add -qb "$1" "$lab/$1" main
  echo ok > "$lab/$1/$1"
  git -C "$lab/$1" add "$1"
  git -C "$lab/$1" commit -qm "$1"
}
json() { perl -MJSON::PP -0777 -e 'my $x=decode_json(<STDIN>); die "assertion: $ARGV[0]" unless eval $ARGV[0]' "$1"; }
new_branch one
"$P" history --json | json '!@$x'
touch "$lab/move"
"$P" ship -C "$lab/one" -o review=off -o logs=full > "$lab/out" 2>&1 || { cat "$lab/out"; exit 1; }
[ "$(wc -l < "$lab/calls")" -eq 2 ]
git cat-file -e main:one
dir=$("$P" logs -C "$lab/one" --path)
id=${dir##*-}
grep -q "$id" "$lab/out"
[ "$("$P" logs "$id" --stage tests | grep -c gate-marker)" = 2 ]
"$P" history --json | json '@$x==1 && $x->[0]{exit_code}==0 && $x->[0]{tests}[1]{reason} eq "target_changed" && !$x->[0]{tests}[0]{used_for_merge}'
git worktree remove "$lab/one"
"$P" logs "$id" | grep 'one is on main' >/dev/null
echo "PASS retest after target move and lookup after removal"

# A package manager can append two lines before an agent reads only the last four.
check_failure_hint() {
  { cat "$1"; printf '%s\n' 'package script failed' 'package manager warning'; } |
    tail -4 | grep -F 'ship: exit 1' | grep -F -- "$2" >/dev/null
}

# The latest worktree output is still available even without raw archiving.
new_branch second
new_branch third
rc=0
"$P" ship -C "$lab/second" -o review=off -o 'test=echo private-value; false' >"$lab/red" 2>&1 || rc=$?
[ "$rc" = 1 ]
gd=$(git -C "$lab/second" rev-parse --absolute-git-dir)
check_failure_hint "$lab/red" "$gd/ship-test.log"
grep -q private-value "$gd/ship-test.log"
grep -q '^1 ' "$gd/ship-result"
! grep -R -q private-value .git/polyship/logs || exit 1
"$P" logs -C "$lab/second" | grep 'failed (exit 1)' >/dev/null
"$P" history --json | json '$x->[0]{mode} eq "summary" && $x->[0]{tests}[0]{result} eq "failed"'
if "$P" logs -C "$lab/second" --stage tests > "$lab/output" 2>&1; then exit 1; fi
"$P" ship -C "$lab/second" -o logs=off -o review=off > "$lab/off" 2>&1
"$P" history --json | json '@$x==2'
"$P" logs -C "$lab/second" --follow >"$lab/events"
grep -q 'event=tests.finish' "$lab/events"
[ "$(grep -c 'event=ship.start' "$lab/events")" -eq 1 ]
echo 'PASS summary excludes output and off preserves latest-run files'

# Exercise live selection, distinct IDs and an actual wait for a different holder.
new_branch fourth
"$P" merge -C "$lab/third" -o logs=full -o 'prepare=touch "$ROOT/inside"; for n in $(seq 1 300); do [ ! -f "$ROOT/go" ] || break; sleep .1; done' >"$lab/third.out" 2>&1 &
holder=$!
wait_marker() {
  local n=0
  until [ -e "$1" ] && grep -q "$2" "$1"; do
    n=$((n+1)); [ "$n" -lt 150 ] || { cat "$lab"/*.out; return 1; }
    sleep .1
  done
}
for n in $(seq 1 100); do [ ! -e "$lab/inside" ] || break; sleep .1; done
[ -e "$lab/inside" ] || { cat "$lab/third.out"; exit 1; }
"$P" merge -C "$lab/fourth" -o logs=full >"$lab/fourth.out" 2>&1 &
waiter=$!
wait_marker "$lab/fourth.out" 'waiting for the merge lock'
"$P" history --json | json '2==grep { $_->{result} eq "running" } @$x'
"$P" logs -C "$lab/fourth" --follow >"$lab/follow" &
reader=$!
"$P" logs --prune
touch "$lab/go"
wait "$holder"; wait "$waiter"; wait "$reader"
grep -q 'got the merge lock' "$lab/follow"
"$P" history --json | json '@$x==4 && $x->[0]{queue}{wait_ms}>0 && $x->[0]{run_id} ne $x->[1]{run_id}'
"$P" logs --all | grep 'event=lock.acquired' >/dev/null
echo 'PASS concurrent standalone merge, wait, follow and live pruning'

# Expire a run without waiting seven days. A stray file must survive.
touch "$dir/unrelated"
age() {
  perl -MJSON::PP -0777 -i -pe 'my $r=decode_json($_); $r->{finished_ms}-=86400000*$ENV{DAYS}; $_=encode_json($r)' "$dir/result.json"
}
DAYS=8 age
"$P" logs --prune
[ ! -f "$dir/ship.log" ] && [ -f "$dir/result.json" ] || exit 1
DAYS=90 age
"$P" logs --prune
[ ! -f "$dir/result.json" ] && [ -f "$dir/unrelated" ] || exit 1
if "$P" logs ../.git >"$lab/output" 2>&1; then exit 1; fi
echo 'PASS retention and invalid selector'

mv .git/polyship .git/previous
ln -s "$lab/other" .git/polyship
new_branch fifth
"$P" ship -C "$lab/fifth" -o logs=full -o review=off >"$lab/warn" 2>&1
grep -q 'warning: cannot start run archive' "$lab/warn"
git cat-file -e main:fifth
[ ! -e "$lab/other" ]
echo 'PASS unavailable archive warns, rejects symlink and preserves merge'

# A killed command does not execute its EXIT trap. No exit status is known.
rm .git/polyship
mv .git/previous .git/polyship
new_branch killed
"$P" ship -C "$lab/killed" -o review=off -o 'test=echo ready > "$ROOT/ready"; sleep 2' >"$lab/kill.out" 2>&1 &
victim=$!
wait_marker "$lab/ready" ready
kill -KILL "$victim"
wait "$victim" 2>/dev/null || :
"$P" history --json | json '$x->[0]{result} eq "interrupted" && !defined $x->[0]{exit_code} && $x->[0]{stages}[-1]{name} eq "tests"'
echo 'PASS interrupted run retains last stage without an invented outcome'

cat > "$lab/agent" <<'AGENT'
#!/bin/sh
cat >/dev/null
echo review-marker
echo REVIEW OK
AGENT
chmod +x "$lab/agent"
"$P" ship -C "$lab/killed" -o logs=full -o agent="$lab/agent" >"$lab/retry" 2>&1
"$P" logs -C "$lab/killed" --stage review | grep review-marker >/dev/null
"$P" history --json | json '$x->[0]{tests}[0]{used_for_merge} && $x->[0]{review}{agent} eq "agent" && $x->[1]{result} eq "interrupted"'
"$P" history | grep interrupted >/dev/null
echo 'PASS retry retains interrupted attempt and captures review and gate reuse'

# Distinct attempts in the same checkout must not archive one another's output.
new_branch overlap
"$P" ship -C "$lab/overlap" -o logs=full -o review=off \
  -o 'test=echo public; touch "$ROOT/hold"; for n in $(seq 1 150); do [ ! -f "$ROOT/end" ] || break; sleep .1; done; false' >"$lab/full.out" 2>&1 &
long=$!
for n in $(seq 1 100); do [ ! -e "$lab/hold" ] || break; sleep .1; done
[ -e "$lab/hold" ]
first=$("$P" logs -C "$lab/overlap" --path)
rc=0
set_POLYSHIP_LOG_MODE=full POLYSHIP_LOG_MODE=full "$P" ship -C "$lab/overlap" -o review=off \
  -o 'test=echo never-archive; false' >"$lab/summary.out" 2>&1 || rc=$?
[ "$rc" = 1 ]
touch "$lab/end"
rc=0; wait "$long" || rc=$?
[ "$rc" = 1 ]
grep -q public "$first/tests.log"
check_failure_hint "$lab/full.out" "$first/tests.log"
if grep -R -q never-archive .git/polyship/logs; then exit 1; fi
echo 'PASS explicit opt-in and private concurrent transcripts'

# A failure under the lock must point at the merge output, not a passing pre-queue test.
rc=0
"$P" ship -C "$lab/overlap" -o logs=off -o review=off -o prepare=false >"$lab/merge.out" 2>&1 || rc=$?
[ "$rc" = 1 ]
gd=$(git -C "$lab/overlap" rev-parse --absolute-git-dir)
check_failure_hint "$lab/merge.out" "$gd/ship.log"
echo 'PASS failure hints survive shortened output and identify the right log'

# A single oversized run cannot evict previously kept, smaller runs.
previous=$("$P" logs -C "$lab/killed" --path)
perl -e 'truncate($ARGV[0],501*1024*1024) or die $!' "$first/tests.log"
"$P" logs --prune
[ ! -f "$first/tests.log" ] && [ -f "$previous/review.log" ] || exit 1
echo 'PASS keep smaller runs after discarding oversized output'
