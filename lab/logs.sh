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
if "$P" logs --all --path >"$lab/absent" 2>&1; then echo 'FAIL missing journal'; exit 1; fi
[ ! -e .git/polyship ]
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
grep -q "polyship: run $id" "$dir/ship.log"
grep -q "polyship: run $id" "$(git -C "$lab/one" rev-parse --absolute-git-dir)/ship.log"
[ -f "$("$P" logs --all --path)" ]
git worktree remove "$lab/one"
for location in "$lab/elsewhere/one" "$lab/one"; do
  git worktree add -q --detach "$location" main
  if "$P" logs -C "$location" --path >"$lab/none" 2>&1; then echo 'FAIL reused worktree'; exit 1; fi
  [ "$("$P" logs -C "$location" "$id" --path)" = "$dir" ]
  git worktree remove "$location"
done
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
DAYS=6.99 age
"$P" logs --prune
[ -f "$dir/ship.log" ]
DAYS=0.02 age
"$P" logs --prune
[ ! -f "$dir/ship.log" ] && [ -f "$dir/result.json" ] || exit 1
DAYS=82.98 age
"$P" logs --prune
[ -f "$dir/result.json" ]
DAYS=0.02 age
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
dead=$("$P" logs -C "$lab/killed" --path)
killed_gd=$(git -C "$lab/killed" rev-parse --absolute-git-dir)
scratch=("$killed_gd"/.polyship.????????)
[ -s "${scratch[0]}/owner" ]
kill -KILL "$victim"
wait "$victim" 2>/dev/null || :
"$P" history --json | json '$x->[0]{result} eq "interrupted" && !defined $x->[0]{exit_code} && $x->[0]{stages}[-1]{name} eq "tests"'
# A live PID occupied by an unrelated process must not protect a dead run.
OTHER_PID=$$ perl -MJSON::PP -0777 -i -pe 'my $r=decode_json($_); $r->{pid}=0+$ENV{OTHER_PID}; $_=encode_json($r)' "$dead/result.json"
"$P" history --json | json '$x->[0]{result} eq "interrupted"'
echo 'PASS interrupted run retains last stage without an invented outcome'

cat > "$lab/agent" <<'AGENT'
#!/bin/sh
cat >/dev/null
echo review-marker
echo REVIEW OK
AGENT
chmod +x "$lab/agent"
"$P" ship -C "$lab/killed" -o logs=full -o agent="$lab/agent" >"$lab/retry" 2>&1
[ ! -e "${scratch[0]}" ]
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

# Exported variables belong to the caller, including during the locked hook.
new_branch environment
cat > "$lab/check-env" <<'CHECK'
#!/bin/sh
[ "$log_dir" = "$ROOT/reports" ] && [ "$root" = "$ROOT/app" ] &&
  [ "$target:$branch:$lock:$status:$agent_run" = "linux:release:build:clean:job" ] &&
  [ "$bin:$cmd:$model:$round:$rc:$orig:$key" = "local:build:debug:first:ok:src:input" ] &&
  [ "$logs" = reports ] && [ "$stage_file" = report ] || exit 37
echo "$1" >> "$log_dir/build-output"
CHECK
chmod +x "$lab/check-env"
mkdir "$lab/reports"
cat > "$lab/reviewer" <<'REVIEW'
#!/bin/sh
cat >/dev/null
"$ROOT/check-env" agent || exit 37
echo REVIEW OK
REVIEW
chmod +x "$lab/reviewer"
log_dir="$lab/reports" root="$lab/app" logs=reports stage_file=report \
  target=linux branch=release lock=build status=clean agent_run=job \
  bin=local cmd=build model=debug round=first rc=ok orig=src key=input \
  "$P" ship -C "$lab/environment" -o agent="$lab/reviewer" \
    -o 'test="$ROOT/check-env" test' -o 'prepare="$ROOT/check-env" prepare' >"$lab/env.out" 2>&1 || { cat "$lab/env.out"; exit 1; }
[ "$(cat "$lab/reports/build-output")" = "$(printf 'agent\ntest\nprepare')" ]
echo 'PASS adapter, tests and merge preparation receive the caller environment'

# Slow writers must drain before follow or the foreground command returns.
mkdir "$lab/slow"
export REAL_PERL
REAL_PERL=$(command -v perl)
cat > "$lab/slow/perl" <<'WRAPPER'
#!/bin/sh
if [ "$2" = capture ]; then echo $$ >"$ROOT/writer"; fi
if [ "$2" = capture ] && [ -n "$FAIL_WRITER" ]; then exit 19; fi
if [ "$5" = finish ] && [ -n "$HOLD_JOURNAL" ]; then
  "$REAL_PERL" -MFcntl=:flock -e '
    open(my $lock,">>","$ARGV[0]/polyship/logs/.lock") or die $!;
    flock($lock,LOCK_EX) or die $!;
    open(my $ready,">","$ENV{ROOT}/locked") or die $!;
    for (1..150) { last if -e "$ENV{ROOT}/release"; select undef,undef,undef,.1 }
  ' "$3" 7>&- &
  for _ in $(seq 1 150); do [ ! -e "$ROOT/locked" ] || break; sleep .05; done
fi
exec "$REAL_PERL" "$@"
WRAPPER
chmod +x "$lab/slow/perl"
new_branch slowlog
PATH="$lab/slow:$PATH" "$P" ship -C "$lab/slowlog" -o review=off -o logs=full \
  -o 'test=echo yes > "$ROOT/testing"; for n in $(seq 1 150); do [ ! -f "$ROOT/resume" ] || break; sleep .1; done; false' >"$lab/slow.out" 2>&1 &
slow=$!
wait_marker "$lab/testing" yes
"$P" logs -C "$lab/slowlog" --follow > "$lab/follow" &
reader=$!
wait_marker "$lab/follow" 'tests before the queue'
writer=$(cat "$lab/writer")
kill -STOP "$writer"
touch "$lab/resume"
sleep 1
kill -CONT "$writer"
rc=0; wait "$slow" || rc=$?
[ "$rc" = 1 ]
tail -2 "$lab/slow.out" | head -1 | grep -q 'ship: exit 1'
wait "$reader"
tail -2 "$lab/follow" | head -1 | grep -q 'ship: exit 1'
tail -1 "$lab/follow" | grep -q '^ship: time:'
echo 'PASS foreground and follow include the ordered final diagnosis'

# A summary follower can see the final result while the journal is still locked.
HOLD_JOURNAL=1 PATH="$lab/slow:$PATH" "$P" ship -C "$lab/environment" -o review=off >"$lab/summary" 2>&1 &
summary_pid=$!
wait_marker "$lab/summary" 'polyship: run'
latest=$("$P" logs -C "$lab/environment" --path)
wait_marker "$latest/result.json" '"result":"already_landed"'
"$P" logs -C "$lab/environment" --follow >"$lab/live-events" &
reader=$!
wait_marker "$lab/live-events" 'event=ship.start'
touch "$lab/release"
wait "$summary_pid"; wait "$reader"
grep -q 'event=ship.finish' "$lab/live-events"
echo 'PASS summary follow waits for the final journal event'

# One unsafe entry stays unreadable without disabling the other runs.
chmod g+r "$latest"
if "$P" logs -C "$lab/environment" --path >"$lab/unsafe-latest" 2>&1; then exit 1; fi
chmod g-r "$latest"
chmod g+r "$previous"
"$P" history --json 2>"$lab/warning" | json '@$x > 1'
grep -F "$previous" "$lab/warning" | grep -q 'owner'
"$P" ship -C "$lab/environment" -o review=off >"$lab/again" 2>&1
grep -q 'polyship: run ' "$lab/again"
if "$P" logs "${previous##*-}" --path >"$lab/unsafe" 2>&1; then exit 1; fi
chmod g-r "$previous"
echo 'PASS warn about unsafe entries without opening them or blocking new runs'

# A background task with inherited output must not delay the caller.
rc=0
"$P" ship -C "$lab/slowlog" -o review=off -o logs=full -o test=true \
  -o 'prepare=(for n in $(seq 1 60); do [ ! -e "$ROOT/returned" ] || exit 0; sleep .1; done; touch "$ROOT/blocked") & exit 12' \
  >"$lab/daemon.out" 2>&1 || rc=$?
touch "$lab/returned"
[ "$rc" = 1 ] && [ ! -e "$lab/blocked" ] || exit 1
grep -q 'ship: exit 1' "$lab/daemon.out"
echo 'PASS a hook daemon cannot hold the output open'

# Force a collision only on the first 4-byte random draw. The known ID
# belongs to another worktree and must still select its original directory.
cat > "$lab/RepeatID.pm" <<'PERL'
package RepeatID;
use strict;
my $used;
*CORE::GLOBAL::read = sub (*$$;$) {
    if ($0 =~ /logs\.pl$/ && $_[2] == 4 && !$used++) {
        $_[1] = pack('H*',$ENV{REPEAT_ID});
        open(my $fh,'>',"$ENV{ROOT}/injected") or die $!;
        return 4;
    }
    return CORE::read($_[0],$_[1],$_[2],$_[3]//0);
};
1;
PERL
old_id=${previous##*-}
PERL5LIB="$lab" PERL5OPT=-MRepeatID REPEAT_ID="$old_id" \
  "$P" ship -C "$lab/environment" -o review=off >"$lab/redraw" 2>&1
[ -f "$lab/injected" ] && grep -q 'polyship: run ' "$lab/redraw" || exit 1
[ "$("$P" logs "$old_id" --path)" = "$previous" ]
next=$("$P" logs -C "$lab/environment" --path)
[ "${next##*-}" != "$old_id" ]
echo 'PASS a repeated random run ID is redrawn'

# An unavailable capture worker must not strand the run before its EXIT trap.
new_branch no_capture
FAIL_WRITER=1 PATH="$lab/slow:$PATH" "$P" ship -C "$lab/no_capture" -o review=off >"$lab/nowriter" 2>&1 &
command_pid=$!
for _ in $(seq 1 150); do kill -0 "$command_pid" 2>/dev/null || break; sleep .1; done
if kill -0 "$command_pid" 2>/dev/null; then kill -KILL "$command_pid"; echo 'FAIL blocked writer'; exit 1; fi
wait "$command_pid"
grep -q 'warning: cannot capture output' "$lab/nowriter"
git cat-file -e main:no_capture
grep -q '^0 ' "$(git -C "$lab/no_capture" rev-parse --absolute-git-dir)/ship-result"
echo 'PASS capture startup failure preserves the merge and result'

# Speed up only this fixture's clock. The public CLI has no timer setting.
cp -R "${P%/*}" "$lab/fast"
sed 's/my \$minute = 60;/my $minute = 1;/' "${P%/*}/logs.pl" >"$lab/fast/logs.pl"
fast="$lab/fast/polyship"
new_branch ticks
cat >"$lab/quiet" <<'AGENT'
#!/bin/sh
cat >/dev/null
for i in $(seq 1 150); do [ ! -e "$ROOT/reviewed" ] || break; sleep .1; done
echo REVIEW OK
AGENT
chmod +x "$lab/quiet"
"$fast" ship -C "$lab/ticks" -o logs=full -o agent="$lab/quiet" \
  -o 'test=for i in $(seq 1 150); do [ ! -e "$ROOT/tested" ] || break; sleep .1; done; echo marker' \
  -o 'prepare=for i in $(seq 1 150); do [ ! -e "$ROOT/prepared" ] || break; sleep .1; done' \
  >"$lab/ticks.stdout" 2>"$lab/ticks.out" &
ship_pid=$!
wait_marker "$lab/ticks.out" '^ship: waiting for review (2m)$'
touch "$lab/reviewed"
wait_marker "$lab/ticks.out" '^ship: waiting for tests (1m)$'
touch "$lab/tested"
wait_marker "$lab/ticks.out" '^merge: waiting for preparation (1m)$'
touch "$lab/prepared"
wait "$ship_pid"
dir=$("$P" logs -C "$lab/ticks" --path)
grep -q '^ship: waiting for tests (1m)$' "$dir/ship.log"
grep -q '^merge: waiting for preparation (1m)$' "$dir/merge.log"
[ "$(cat "$dir/review.log")" = 'REVIEW OK' ]
[ "$(cat "$dir/tests.log")" = marker ]
if grep -E 'waiting for .+ \([0-9]+m\)' "$lab/ticks.stdout" .git/polyship/logs/polyship.log ||
   grep -q '^ship: waiting for merge' "$lab/ticks.out"; then exit 1; fi
tail -1 "$lab/ticks.stdout" | grep -q '^ship: time:'
git cat-file -e main:ticks
echo 'PASS per-stage heartbeats reach stderr and transcripts, never verdicts, tests or the journal'

# A standalone merge has no transcript by default. Wait behind a real lock
# holder with archiving off, then fail preparation without changing main.
new_branch queued
new_branch holder
"$fast" merge -C "$lab/holder" -o logs=off \
  -o 'prepare=for i in $(seq 1 150); do [ ! -e "$ROOT/unlock" ] || break; sleep .1; done; false' \
  >"$lab/holder.out" 2>&1 &
holder=$!
wait_marker "$lab/holder.out" '^merge: waiting for preparation (1m)$'
"$fast" merge -C "$lab/queued" -o prepare=false >"$lab/queued.out" 2>&1 &
waiter=$!
wait_marker "$lab/queued.out" '^merge: waiting for the merge lock (1m)$'
touch "$lab/unlock"
rc=0; wait "$holder" || rc=$?
[ "$rc" = 1 ]
rc=0; wait "$waiter" || rc=$?
[ "$rc" = 1 ]
grep -q 'got the merge lock' "$lab/queued.out"
grep -q 'MERGE_PREPARE failed' "$lab/queued.out"
echo 'PASS queue wait and preparation report with summary and off, preserving exit codes'
