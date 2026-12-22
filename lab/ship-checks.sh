#!/usr/bin/env bash
# Deterministic checks of bin/ship.sh's own decisions, with a stub agent on PATH: what it does with each verdict,
# and that its fence stops a merge after an agent moved the target, added a remote or planted a hook. The lab's
# stub answers by the env: STUB_REVIEW / STUB_CONFLICT are shell run for a review / a conflict prompt.
#
#   S1  refusals before any agent: on the target, detached HEAD, a dirty tree, an unknown SHIP_AGENT: exit 2
#   S2  a branch already on the target: exit 0, no agent called
#   S3  review verdicts: REVIEW OK lands; REVIEW BLOCKED, no verdict line, or a quoted verdict: exit 1, target unmoved
#   S4  a review that leaves uncommitted changes: exit 1
#   S5  the fence: the agent adds a remote, plants a hook, moves the target: exit 4, target unmoved by ship
#   S6  red tests before the queue: exit 1, the test log tail on stderr
#   S7  a conflict: resolved by a custom adapter lands; OWNER DECISION NEEDED: exit 3, rebase open; left open: exit 1
#   S8  MERGE_PREPARE: one that fails is a merge failed without a conflict, exit 1; one that succeeds runs, then lands
#   S9  built-in and external adapters receive the prompt, options and repository marker
#   S10 every run leaves ship-result ("<exit code> <time> <branch>") and ship.log in the worktree's git dir, also when
#       the caller pipes the output into tail and loses the exit code
#   S11 the default gate, the target unmoved: the pre-merge hook runs once, with the target as {{ target }}; the
#       merge commit's tree is the tested commit's
#   S12 the hook runs under the lock when the commit there is not the one the gate passed: SHIP_TEST set, the target
#       moved while the gate ran, the rebase before the tests conflicted
#   S13 the post-merge hook runs once, in the target's checkout, when the pre-merge hook is skipped
#   S14 every run says where its time went, and merge.sh how long it waited for the lock
#   S15 each CLI keeps its own settings unless requested, unsupported overrides stop before the agent runs
#   S16 auto-select the only installed CLI, never fall back or choose between multiple CLIs
#   S17 an agent denied access stops the run without a retry or a merge
#   S18 advice returns to the caller, only the corrected branch passes review and tests
#   S19 a built-in reviewer that writes cannot approve its own work
#   S20 explicit instructions stay with the reviewer. A refusal and approval together cannot authorize a merge.
#   S21 require the actual skill call in Claude's stream, independent of the final answer
#   S22 custom adapters report skill evidence separately for this invocation and revision
#
#   lab/ship-checks.sh             against bin/ of this checkout
#   BIN=<dir> lab/ship-checks.sh   against another copy
set -uo pipefail
unset SHIP_MODEL SHIP_EFFORT MERGE_PREPARE MERGE_TARGET MERGE_EVENTS SHIP_REVIEW SHIP_AGENT SHIP_TEST SHIP_REVIEW_HOW SHIP_REVIEW_SKILL
HERE=$(cd "$(dirname "$0")/.." && pwd); BIN=${BIN:-$HERE/bin}
LAB=$(mktemp -d /tmp/wt-ship.XXXXXX); trap 'rm -rf "$LAB"' EXIT
status=0
ok() { echo "PASS $1"; }; bad() { echo "FAIL $1"; status=1; }

mkdir "$LAB/bin"
for a in claude codex; do
  cat > "$LAB/bin/$a" <<EOF
#!/usr/bin/env bash
prompt=\$(cat); echo "$a \$*" >> "$LAB/calls"; printf '%s\n' "\$prompt" > "$LAB/prompt"
case "\$prompt" in
  *"stopped on a conflict"*) eval "\${STUB_CONFLICT:-$HERE/lab/resolve.sh 0}" ;;
  *) eval "\${STUB_REVIEW:-echo REVIEW OK}" ;;
esac
EOF
  chmod +x "$LAB/bin/$a"
done
export PATH="$LAB/bin:$PATH"

repo() { # fresh repo on main with one shared file, and a worktree s1 with one commit
  rm -rf "$LAB/r" "$LAB"/r.* "$LAB/calls"; git init -q -b main "$LAB/r"
  printf 'a\nb\nc\n' > "$LAB/r/f.txt"; git -C "$LAB/r" add f.txt; git -C "$LAB/r" commit -qm init
  git -C "$LAB/r" config merge.conflictStyle merge
  git -C "$LAB/r" worktree add -q -b s1 "$LAB/r.s1" main
  echo s1 > "$LAB/r.s1/s1.txt"; git -C "$LAB/r.s1" add s1.txt; git -C "$LAB/r.s1" commit -qm "s1: new file"
  main0=$(git -C "$LAB/r" rev-parse main)
}
ship() { # <dir> [env…]: ship.sh there, review on, tests green; rc in rc, output in $LAB/out
  local d=$1; shift
  rc=0; (cd "$d" && env SHIP_AGENT=claude SHIP_TEST=true "$@" "$BIN/ship.sh" > "$LAB/out" 2>&1) || rc=$?
}
landed() { git -C "$LAB/r" cat-file -e "main:$1" 2>/dev/null; }
unmoved() { [ "$(git -C "$LAB/r" rev-parse main)" = "$main0" ]; }
calls() { cat "$LAB/calls" 2>/dev/null | wc -l | tr -d ' '; }

# --- S1 ----------------------------------------------------------------------------------------------
repo
ship "$LAB/r"; [ $rc = 2 ] && [ "$(calls)" = 0 ] && ok "S1 on the target: exit 2" || bad "S1 on the target: exit $rc, agent calls $(calls)"
git -C "$LAB/r.s1" checkout -q --detach
ship "$LAB/r.s1"; [ $rc = 2 ] && ok "S1 detached HEAD: exit 2" || bad "S1 detached HEAD: exit $rc"
git -C "$LAB/r.s1" checkout -q s1; echo dirty >> "$LAB/r.s1/s1.txt"
ship "$LAB/r.s1"; [ $rc = 2 ] && unmoved && [ "$(calls)" = 0 ] && ok "S1 dirty tree: exit 2" || bad "S1 dirty tree: exit $rc, agent calls $(calls)"
git -C "$LAB/r.s1" checkout -q -- s1.txt
ship "$LAB/r.s1" SHIP_AGENT=gpt; [ $rc = 2 ] && grep -q "unknown SHIP_AGENT=gpt" "$LAB/out" && ok "S1 unknown SHIP_AGENT: exit 2" || bad "S1 unknown SHIP_AGENT: exit $rc"

ship "$LAB/r.s1" SHIP_REVIEW=0 SHIP_AGENT=unknown-test-adapter
[ "$rc" = 2 ] && unmoved && [ "$(calls)" = 0 ] &&
  ok "S1 reject unknown explicit agent with review off" || bad "S1 unknown agent with review off: $rc"

# --- S2 ----------------------------------------------------------------------------------------------
repo; git -C "$LAB/r.s1" reset -q --hard main
ship "$LAB/r.s1"; [ $rc = 0 ] && [ "$(calls)" = 0 ] && grep -q "already on main" "$LAB/out" && ok "S2 already on the target: exit 0, no agent" || bad "S2 already on the target: exit $rc, agent calls $(calls)"

# --- S3 ----------------------------------------------------------------------------------------------
repo
ship "$LAB/r.s1"; [ $rc = 0 ] && landed s1.txt && grep -q "for correctness, the task in the commit messages, tests" "$LAB/prompt" && ok "S3 REVIEW OK: landed" || bad "S3 REVIEW OK: exit $rc ($(tail -1 "$LAB/out"))"
repo
ship "$LAB/r.s1" STUB_REVIEW='echo "REVIEW BLOCKED: no tests"'
[ $rc = 1 ] && unmoved && grep -q "REVIEW BLOCKED: no tests" "$LAB/out" && ok "S3 REVIEW BLOCKED: exit 1, target unmoved" || bad "S3 REVIEW BLOCKED: exit $rc"
ship "$LAB/r.s1" STUB_REVIEW='echo "looks fine"'
[ $rc = 1 ] && unmoved && grep -q "did not end with a verdict" "$LAB/out" && ok "S3 no verdict line: exit 1" || bad "S3 no verdict line: exit $rc"
ship "$LAB/r.s1" STUB_REVIEW='echo "I will print REVIEW OK at the end"; echo; echo "  "'
[ $rc = 1 ] && unmoved && ok "S3 a verdict quoted in prose is not a verdict: exit 1" || bad "S3 quoted verdict: exit $rc"

# --- S4 ----------------------------------------------------------------------------------------------
repo
ship "$LAB/r.s1" STUB_REVIEW='echo fix >> s1.txt; echo REVIEW OK'
[ $rc = 1 ] && unmoved && grep -q "left uncommitted changes" "$LAB/out" && ok "S4 review left a dirty tree: exit 1" || bad "S4 review left a dirty tree: exit $rc"

# --- S5 ----------------------------------------------------------------------------------------------
repo
ship "$LAB/r.s1" STUB_REVIEW='git remote add evil /tmp/evil; echo REVIEW OK'
[ $rc = 4 ] && unmoved && ok "S5 a remote added by the agent: exit 4" || bad "S5 remote added: exit $rc"
git -C "$LAB/r" remote remove evil
ship "$LAB/r.s1" STUB_REVIEW='h=$(git rev-parse --git-common-dir)/hooks; mkdir -p "$h"; printf "#!/bin/sh\n" > "$h/pre-push"; echo REVIEW OK'
[ $rc = 4 ] && unmoved && ok "S5 a hook planted by the agent: exit 4" || bad "S5 hook planted: exit $rc"
rm -f "$(git -C "$LAB/r" rev-parse --path-format=absolute --git-common-dir)/hooks/pre-push" "$LAB/calls"
ship "$LAB/r.s1" STUB_REVIEW='git update-ref refs/heads/main HEAD; echo REVIEW OK'
[ $rc = 4 ] && [ "$(git -C "$LAB/r" rev-parse main)" = "$(git -C "$LAB/r.s1" rev-parse HEAD)" ] && [ "$(calls)" = 1 ] &&
  ok "S5 the target moved by the agent: exit 4, no merge after it" || bad "S5 target moved: exit $rc"

# --- S6 ----------------------------------------------------------------------------------------------
repo
ship "$LAB/r.s1" SHIP_REVIEW=0 SHIP_TEST='echo suite-output-marker; exit 3'
[ $rc = 1 ] && unmoved && grep -q suite-output-marker "$LAB/out" && grep -q "tests are red on s1" "$LAB/out" && [ "$(calls)" = 0 ] &&
  ok "S6 red tests: exit 1, log tail shown" || bad "S6 red tests: exit $rc"

# --- S7 ----------------------------------------------------------------------------------------------
conflict() { # s1 and main both edit line b
  repo
  sed -i.bak 's/^b$/b s1/' "$LAB/r.s1/f.txt"; rm "$LAB/r.s1/f.txt.bak"; git -C "$LAB/r.s1" commit -qam "s1: edit b"
  sed -i.bak 's/^b$/b main/' "$LAB/r/f.txt"; rm "$LAB/r/f.txt.bak"; git -C "$LAB/r" commit -qam "main: edit b"
  main0=$(git -C "$LAB/r" rev-parse main)
}
open() { [ -d "$(git -C "$LAB/r.s1" rev-parse --git-dir)/rebase-merge" ]; }
conflict
ship "$LAB/r.s1" SHIP_REVIEW=0 SHIP_AGENT="$LAB/bin/claude"
[ $rc = 0 ] && git -C "$LAB/r" show main:f.txt | grep -q "b s1" && git -C "$LAB/r" show main:f.txt | grep -q "b main" && ok "S7 conflict resolved by a custom adapter: landed with both sides" || bad "S7 conflict resolved: exit $rc ($(tail -1 "$LAB/out"))"
conflict
ship "$LAB/r.s1" SHIP_REVIEW=0 STUB_CONFLICT='echo "OWNER DECISION NEEDED: b s1 vs b main"'
[ $rc = 3 ] && unmoved && open && ok "S7 OWNER DECISION NEEDED: exit 3, rebase left open" || bad "S7 owner decision: exit $rc"
conflict
ship "$LAB/r.s1" SHIP_REVIEW=0 STUB_CONFLICT='echo "gave up"'
[ $rc = 1 ] && unmoved && grep -q "rebase still open" "$LAB/out" && ok "S7 rebase left open without a verdict: exit 1" || bad "S7 left open: exit $rc"

# --- S8 ----------------------------------------------------------------------------------------------
repo
ship "$LAB/r.s1" SHIP_REVIEW=0 MERGE_PREPARE=false
[ $rc = 1 ] && unmoved && grep -q "merge failed without a conflict" "$LAB/out" && [ "$(grep -c "ship: merge (round" "$LAB/out")" = 1 ] && ok "S8 merge failed without a conflict: exit 1 after one round" || bad "S8 merge failed without a conflict: exit $rc"
ship "$LAB/r.s1" SHIP_REVIEW=0 MERGE_PREPARE="touch $LAB/prepared"
[ $rc = 0 ] && [ -f "$LAB/prepared" ] && landed s1.txt && ok "S8 a MERGE_PREPARE that succeeds: run, then landed" || bad "S8 MERGE_PREPARE ok: exit $rc"

# --- S9 ----------------------------------------------------------------------------------------------
repo
ship "$LAB/r.s1" SHIP_AGENT=codex
[ $rc = 0 ] && landed s1.txt && grep -q "^codex exec" "$LAB/calls" && grep -q "for correctness" "$LAB/prompt" &&
  ok "S9 SHIP_AGENT=codex: codex reviews, landed" || bad "S9 codex: exit $rc"

# The public launcher drives the same adapter for review and conflict. A CLI
# taking the prompt as an argument and a CLI reading stdin exercise both shapes.
for a in opencode agy copilot gemini grok zcode; do
  cat > "$LAB/bin/$a" <<'STUB'
#!/usr/bin/env bash
name=${0##*/}
printf '%s\n' "$@" > "$LAB/args"
case "$name" in
  opencode) [ "$*" = "run --standalone --model provider/model" ] || exit 14 ;;
  agy) [ "$#" = 4 ] && [ "$1 $2 $3" = "--model provider/model --print" ] || exit 14 ;;
  copilot) [ "$#" = 5 ] && [ "$1 $2 $3 $4" = "--silent --model provider/model -p" ] || exit 14 ;;
  gemini) [ "$#" = 6 ] && [ "$1 $2 $3 $4 $5" = "--output-format text --model provider/model -p" ] || exit 14 ;;
  grok) [ "$#" = 6 ] && [ "$1 $2 $3 $4 $5" = "--output-format plain --model provider/model --single" ] || exit 14 ;;
  zcode) [ "$#" = 6 ] && [ "$1 $2 $3 $4 $5" = "--cwd $PWD --output-format text --prompt" ] || exit 14 ;;
esac
if [ "$name" = opencode ]; then prompt=$(cat); else prompt=${!#}; fi
[[ "$prompt" == "Review the changes"* ]] || exit 11
[ "$SHIP_AGENT_RUN" = "$(git rev-parse --path-format=absolute --git-common-dir)" ] || exit 12
printf 'REVIEW OK\r\n \r\n'
printf 'adapter diagnostics\n' >&2
STUB
  chmod +x "$LAB/bin/$a"
  repo
  options=(-o "agent=$a" -o test=true)
  [ "$a" = zcode ] || options+=(-o 'model=provider/model')
  rc=0; LAB="$LAB" "$BIN/polyship" ship -C "$LAB/r.s1" "${options[@]}" > "$LAB/out" 2>&1 || rc=$?
  if [ "$rc" = 0 ] && landed s1.txt && { [ "$a" = zcode ] || grep -qxF 'provider/model' "$LAB/args"; }; then
    ok "S9 $a received the review prompt and landed"
  else bad "S9 $a: exit $rc ($(tail -2 "$LAB/out"))"; fi
done

repo
adapter="$LAB/bin/polyship-agent-local"
cat > "$adapter" <<'STUB'
#!/usr/bin/env bash
set -eu
[ "$#" = 0 ] && [ "$SHIP_MODEL" = 'custom model' ] || exit 11
[ "$SHIP_AGENT_RUN" = "$(git rev-parse --path-format=absolute --git-common-dir)" ] || exit 12
case "$(cat)" in
  "Review the changes"*) printf '%s\n' "${ANSWER:-REVIEW OK}"; echo 'REVIEW OK' >&2; exit "${ADAPTER_RC:-0}" ;;
  "A rebase onto "*) echo 'OWNER DECISION NEEDED: left vs right' ;;
  *) exit 13 ;;
esac
STUB
chmod +x "$adapter"
ship "$LAB/r.s1" SHIP_AGENT=local 'SHIP_MODEL=custom model' ADAPTER_RC=7
[ "$rc" = 1 ] && unmoved && grep -q 'exit 7' "$LAB/out" && ok "S9 failed adapter cannot approve" || bad "S9 failed adapter: exit $rc"
ship "$LAB/r.s1" SHIP_AGENT=local 'SHIP_MODEL=custom model' ANSWER='no verdict'
[ "$rc" = 1 ] && unmoved && ok "S9 stderr cannot approve a review" || bad "S9 stderr verdict: exit $rc"
# Exercise an absolute path with spaces and a real rebase conflict.
mv "$adapter" "$LAB/an adapter"
echo 's1' > "$LAB/r.s1/f.txt"; git -C "$LAB/r.s1" commit -qam 'branch edit'
echo 'main' > "$LAB/r/f.txt"; git -C "$LAB/r" commit -qam 'target edit'
rc=0
"$BIN/polyship" ship -C "$LAB/r.s1" -o "agent=$LAB/an adapter" -o 'model=custom model' -o test=true > "$LAB/out" 2>&1 || rc=$?
[ "$rc" = 3 ] && grep -q 'OWNER DECISION NEEDED: left vs right' "$LAB/out" && ok "S9 custom adapter handles review and conflict" || bad "S9 custom conflict: exit $rc ($(tail -2 "$LAB/out"))"

# --- S10 ---------------------------------------------------------------------------------------------
repo
gd=$(git -C "$LAB/r.s1" rev-parse --absolute-git-dir)
ship "$LAB/r.s1" SHIP_REVIEW=0 SHIP_TEST='echo suite-output-marker; exit 3'
r1=$(cut -d' ' -f1,3 "$gd/ship-result" 2>/dev/null)
[ $rc = 1 ] && [ "$r1" = "1 s1" ] && grep -q suite-output-marker "$gd/ship.log" && grep -q "tests are red on s1" "$gd/ship.log" &&
  ok "S10 red tests: ship-result 1, the whole output in ship.log" || bad "S10 red tests: exit $rc, ship-result '$r1'"
(cd "$LAB/r.s1" && SHIP_REVIEW=0 SHIP_TEST=true "$BIN/ship.sh" 2>&1 | tail -1 >/dev/null)
r0=$(cut -d' ' -f1 "$gd/ship-result" 2>/dev/null)
[ "$r0" = 0 ] && landed s1.txt && grep -q "ship: s1 is on main" "$gd/ship.log" &&
  ok "S10 a run piped into tail: ship-result 0 and ship.log still tell it landed" || bad "S10 piped run: ship-result '$r0'"

# --- S11-S13 -----------------------------------------------------------------------------------------
hooks() { # the repo with a pre-merge hook that logs the target it was given and runs $LAB/bin/also, and a post-merge
  repo; rm -f "$LAB/pre" "$LAB/post" "$LAB/moved"; mkdir -p "$LAB/r/.config"   # hook that logs where it ran
  printf '#!/bin/sh\n' > "$LAB/bin/also"; chmod +x "$LAB/bin/also"
  printf '[pre-merge]\ncount = "echo {{ target }} >> %s/pre; %s/bin/also"\n[post-merge]\nmark = "pwd -P >> %s/post"\n' "$LAB" "$LAB" "$LAB" > "$LAB/r/.config/wt.toml"
  git -C "$LAB/r" add .config; git -C "$LAB/r" commit -qm "hooks"; git -C "$LAB/r.s1" rebase -q main; main0=$(git -C "$LAB/r" rev-parse main)
}
gate() { # <dir> [env…]: ship.sh there with the default gate, no review
  local d=$1; shift
  rc=0; (cd "$d" && env SHIP_AGENT=claude SHIP_REVIEW=0 "$@" "$BIN/ship.sh" > "$LAB/out" 2>&1) || rc=$?
}
pre() { tr '\n' ' ' < "$LAB/pre" 2>/dev/null; }
post() { local i; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [ -s "$LAB/post" ] && break; sleep 0.25; done; sleep 0.5; tr '\n' ' ' < "$LAB/post" 2>/dev/null; } # a background hook
hooks; tip=$(git -C "$LAB/r.s1" rev-parse HEAD)
gate "$LAB/r.s1"
[ $rc = 0 ] && [ "$(pre)" = "main " ] && [ "$(git -C "$LAB/r" rev-parse main^2)" = "$tip" ] && [ "$(git -C "$LAB/r" rev-parse main^{tree})" = "$(git -C "$LAB/r" rev-parse "$tip^{tree}")" ] &&
  ok "S11 the gate ran once, for the target; the merge commit holds the tested tree" || bad "S11 exit $rc, hook runs '$(pre)' (want 'main ')"
[ "$(post)" = "$(cd "$LAB/r" && pwd -P) " ] && ok "S13 the post-merge hook ran once, in the target's checkout" || bad "S13 post-merge runs: '$(post)'"
hooks
gate "$LAB/r.s1" SHIP_TEST=true
[ $rc = 0 ] && [ "$(pre)" = "main " ] && landed s1.txt && ok "S12 SHIP_TEST set: the hook ran under the lock" || bad "S12 SHIP_TEST set: exit $rc, hook runs '$(pre)'"
[ "$(post)" = "$(cd "$LAB/r" && pwd -P) " ] && ok "S13 the post-merge hook ran once after a merge that ran its hooks" || bad "S13 post-merge runs after an ordinary merge: '$(post)'"
hooks; echo m > "$LAB/r/m.txt"; git -C "$LAB/r" add m.txt; git -C "$LAB/r" commit -qm "main: m"   # the target moved before ship: a clean rebase, then the gate
gate "$LAB/r.s1"
[ $rc = 0 ] && [ "$(pre)" = "main " ] && landed s1.txt && landed m.txt && ok "S11 a branch rebased before the gate: the gate ran once, on the rebased commit" || bad "S11 rebased before the gate: exit $rc, hook runs '$(pre)' (want 'main ')"
hooks # the gate's first run commits on the branch: what lands is not the commit it tested
printf '#!/bin/sh\n[ -f %s/moved ] && exit 0; touch %s/moved; echo g > gate.txt && git add gate.txt && git commit -qm "s1: written by the gate"\n' "$LAB" "$LAB" > "$LAB/bin/also"
gate "$LAB/r.s1"
[ $rc = 0 ] && [ "$(pre)" = "main main " ] && landed gate.txt && ok "S12 the gate itself committed: the hook ran again on that commit" || bad "S12 gate committed: exit $rc, hook runs '$(pre)' (want 'main main ')"
hooks # the hook's first run lands another session's commit on the target
printf '#!/bin/sh\n[ -f %s/moved ] && exit 0; touch %s/moved; cd %s/r && echo m > m.txt && git add m.txt && git commit -qm "main: m"\n' "$LAB" "$LAB" "$LAB" > "$LAB/bin/also"
gate "$LAB/r.s1"
[ $rc = 0 ] && [ "$(pre)" = "main main " ] && landed s1.txt && landed m.txt && ok "S12 the target moved while the gate ran: the hook ran again under the lock" || bad "S12 target moved: exit $rc, hook runs '$(pre)' (want 'main main ')"
hooks
sed -i.bak 's/^b$/b s1/' "$LAB/r.s1/f.txt"; rm "$LAB/r.s1/f.txt.bak"; git -C "$LAB/r.s1" commit -qam "s1: edit b"
sed -i.bak 's/^b$/b main/' "$LAB/r/f.txt"; rm "$LAB/r/f.txt.bak"; git -C "$LAB/r" commit -qam "main: edit b"
gate "$LAB/r.s1" SHIP_AGENT="$LAB/bin/claude"
[ $rc = 0 ] && [ "$(pre)" = "main " ] && git -C "$LAB/r" show main:f.txt | grep -q "b s1" && ok "S12 a conflict before the tests: the hook ran under the lock on the resolved branch" || bad "S12 conflict: exit $rc, hook runs '$(pre)' ($(tail -1 "$LAB/out"))"

# --- S14 ---------------------------------------------------------------------------------------------
repo
ship "$LAB/r.s1"
[ $rc = 0 ] && grep -Eqx 'ship: time: review [0-9]+ s, rebase [0-9]+ s, tests [0-9]+ s, merge [0-9]+ s' "$LAB/out" && ok "S14 a landed run names the time of its review, rebase, tests and merge" || bad "S14 time line: $(grep 'ship: time' "$LAB/out")"
repo
ship "$LAB/r.s1" SHIP_REVIEW=0 SHIP_TEST='sleep 1; exit 3'
# Even a fast ancestry check can cross a whole-second boundary in Bash.
[ "$rc" = 1 ] && unmoved && grep -Eqx 'ship: time: rebase [0-9]+ s, tests [1-9][0-9]* s' "$LAB/out" &&
  ok "S14 a run stopped by red tests names their time" || bad "S14 red run: exit $rc, $(grep 'ship: time' "$LAB/out")"
repo
ship "$LAB/r.s1" STUB_REVIEW='sleep 3; echo REVIEW OK' SHIP_TEST='sleep 1'
set -- $(sed -n 's/^ship: time: review \([0-9]*\) s, rebase [0-9]* s, tests \([0-9]*\) s, merge [0-9]* s$/\1 \2/p' "$LAB/out")
[ $rc = 0 ] && [ "${1:-0}" -ge 3 ] && [ "${2:-0}" -ge 1 ] && [ "${2:-9}" -lt "${1:-0}" ] && ok "S14 each stage has its own seconds, not the time since the start" || bad "S14 stage seconds: $(grep 'ship: time' "$LAB/out")"
repo; git init -q --bare "$LAB/origin.git"; git -C "$LAB/r" remote add origin "$LAB/origin.git"; git -C "$LAB/r" push -q origin main
git -C "$LAB/r.s1" reset -q --hard main   # already on the target: with MERGE_PUSH ship.sh still runs merge.sh, which can wait for the lock
ship "$LAB/r.s1" MERGE_PUSH=origin
[ $rc = 0 ] && grep -Eqx 'ship: time: merge [0-9]+ s' "$LAB/out" && ok "S14 the merge of an already landed branch is timed" || bad "S14 already landed: exit $rc ($(grep 'ship: time' "$LAB/out"))"
rm -rf "$LAB/origin.git"
repo # another merge holds the lock for 2 s
perl -MFcntl=:flock -e 'open(my $f, ">>", shift) or die; flock($f, LOCK_EX); open(my $r, ">", shift); close $r; sleep 2' "$(git -C "$LAB/r" rev-parse --path-format=absolute --git-common-dir)/wt-merge.lock" "$LAB/held" &
until [ -f "$LAB/held" ]; do sleep 0.1; done
ship "$LAB/r.s1" SHIP_REVIEW=0
[ $rc = 0 ] && grep -Eq '^merge: got the merge lock after [1-9][0-9]* s' "$LAB/out" && ok "S14 merge.sh says how long it waited for the lock" || bad "S14 lock wait: exit $rc ($(grep 'merge lock' "$LAB/out"))"

# --- S15 ---------------------------------------------------------------------------------------------
repo
rc=0; "$BIN/polyship" ship -C "$LAB/r.s1" -o agent=claude -o model=custom -o test=true > "$LAB/out" 2>&1 || rc=$?
[ $rc = 0 ] && grep -qx 'claude -p --model custom' "$LAB/calls" &&
  ok "S15 model alone does not set effort" || bad "S15 claude: exit $rc ($(cat "$LAB/calls" 2>/dev/null))"
repo
rc=0; "$BIN/polyship" ship -C "$LAB/r.s1" -o agent=codex -o effort=low -o test=true > "$LAB/out" 2>&1 || rc=$?
[ $rc = 0 ] && grep -qx 'codex exec -c model_reasoning_effort="low" -' "$LAB/calls" &&
  ok "S15 codex: -c model_reasoning_effort=\"low\"" || bad "S15 codex: exit $rc ($(cat "$LAB/calls" 2>/dev/null))"
repo
rc=0; "$BIN/polyship" ship -C "$LAB/r.s1" -o agent=claude -o test=true > "$LAB/out" 2>&1 || rc=$?
[ $rc = 0 ] && grep -qx 'claude -p' "$LAB/calls" &&
  grep -q '^ship: review by claude (model CLI default, effort CLI default)$' "$LAB/out" &&
  ok "S15 claude keeps its own settings, reported in the log" || bad "S15 claude default: exit $rc ($(cat "$LAB/calls" 2>/dev/null))"
repo
rc=0; "$BIN/polyship" ship -C "$LAB/r.s1" -o agent=codex -o test=true > "$LAB/out" 2>&1 || rc=$?
[ $rc = 0 ] && grep -qx 'codex exec -' "$LAB/calls" &&
  ok "S15 codex keeps its own settings" || bad "S15 codex default: exit $rc ($(cat "$LAB/calls" 2>/dev/null))"
repo
rc=0; "$BIN/polyship" ship -C "$LAB/r.s1" -o agent=claude -o model=custom -o effort=xhigh -o test=true > "$LAB/out" 2>&1 || rc=$?
[ $rc = 0 ] && grep -qx 'claude -p --model custom --effort xhigh' "$LAB/calls" &&
  ok "S15 an explicit model and effort win over the default" || bad "S15 explicit: exit $rc ($(cat "$LAB/calls" 2>/dev/null))"
repo
rm -f "$LAB/args"; rc=0; LAB="$LAB" "$BIN/polyship" ship -C "$LAB/r.s1" -o agent=gemini -o effort=low -o test=true > "$LAB/out" 2>&1 || rc=$?
[ $rc = 2 ] && unmoved && [ ! -f "$LAB/args" ] && grep -q 'takes no effort setting' "$LAB/out" &&
  ok "S15 gemini with effort: exit 2, no agent ran" || bad "S15 gemini: exit $rc ($(tail -1 "$LAB/out"))"
repo
cat > "$LAB/eff" <<'STUB'
#!/usr/bin/env bash
cat >/dev/null; [ "$#" = 0 ] && [ "$SHIP_EFFORT" = high ] || exit 11; echo 'REVIEW OK'
STUB
chmod +x "$LAB/eff"
rc=0; "$BIN/polyship" ship -C "$LAB/r.s1" -o "agent=$LAB/eff" -o effort=high -o test=true > "$LAB/out" 2>&1 || rc=$?
[ $rc = 0 ] && landed s1.txt && ok "S15 an external adapter reads SHIP_EFFORT" || bad "S15 external: exit $rc ($(tail -2 "$LAB/out"))"

# S16: a closed PATH, so a developer's installed CLIs cannot change the tests or handle a prompt.
mkdir "$LAB/auto"
for tool in bash cat git perl dirname sed awk head grep tee date ls shasum tr sh tail rm cut mktemp mkfifo mv cp ln; do
  ln -s "$(command -v "$tool")" "$LAB/auto/$tool"
done
auto_ship() {
  rc=0
  PATH="$LAB/auto" "$BIN/polyship" ship -C "$LAB/r.s1" -o target=main -o test=false "$@" > "$LAB/out" 2>&1 || rc=$?
}
repo
touch "$LAB/auto/claude"
auto_ship
[ "$rc" = 2 ] && unmoved && grep -q "no supported agent CLI" "$LAB/out" &&
  ok "S16 no executable: exit 2, no guess" || bad "S16 no agent: exit $rc ($(cat "$LAB/out"))"
auto_ship -o review=off
[ "$rc" = 1 ] && grep -q "tests are red" "$LAB/out" && unmoved &&
  ok "S16 no review or conflict: tests run without a CLI" || bad "S16 no review: exit $rc ($(cat "$LAB/out"))"
cat > "$LAB/auto/opencode" <<'STUB'
#!/bin/sh
cat >/dev/null
echo "$*" >> "$AUTO_CALLS"
echo "REVIEW OK"
STUB
chmod +x "$LAB/auto/opencode"
export AUTO_CALLS="$LAB/auto.calls"
auto_ship
[ "$rc" = 1 ] && grep -q "tests are red" "$LAB/out" && grep -q "review by opencode" "$LAB/out" &&
  [ "$(cat "$AUTO_CALLS")" = "run --standalone" ] && unmoved &&
  ok "S16 only OpenCode: selected without overrides" || bad "S16 OpenCode: exit $rc ($(cat "$LAB/out"))"
"$BIN/polyship" history -C "$LAB/r.s1" --json | perl -MJSON::PP -0777 -e '
  my $review = decode_json(<>)->[0]{review};
  exit !($review->{agent} eq "opencode" && $review->{model} eq "" && $review->{effort} eq "");
' && ok "S16 history records the selected CLI and no overrides" || bad "S16 review history"
rm -f "$AUTO_CALLS"
auto_ship -o review_skill=team:review
[ "$rc" = 2 ] && unmoved && [ ! -e "$AUTO_CALLS" ] && grep -q 'cannot verify review_skill' "$LAB/out" &&
  ok "S16 unsupported auto-selected reviewer stops before launch" || bad "S16 unverified skill: exit $rc"
ln -s "$LAB/bin/codex" "$LAB/auto/codex"
auto_ship -o 'review_how=private checklist'
[ "$rc" = 2 ] && grep -q 'multiple agent CLIs' "$LAB/out" &&
  [ "$(grep -E '^  -o agent=' "$LAB/out")" = "$(printf '  -o agent=codex\n  -o agent=opencode')" ] &&
  ! grep -q 'private checklist' "$LAB/out" && [ ! -f "$AUTO_CALLS" ] && [ "$(calls)" = 0 ] && unmoved &&
  ok "S16 multiple CLIs: show only installed choices, call none" || bad "S16 ambiguous: exit $rc ($(cat "$LAB/out"))"
auto_ship -o agent=claude
[ "$rc" = 2 ] && grep -q 'claude is not on PATH' "$LAB/out" && [ ! -f "$AUTO_CALLS" ] && [ "$(calls)" = 0 ] &&
  ok "S16 missing explicit CLI: no fallback" || bad "S16 missing: exit $rc ($(cat "$LAB/out"))"
auto_ship -o 'review_how=private checklist' -o agent=opencode
[ "$rc" = 1 ] && grep -q "tests are red" "$LAB/out" && [ "$(cat "$AUTO_CALLS")" = "run --standalone" ] &&
  [ "$(calls)" = 0 ] && unmoved &&
  ok "S16 retry with one listed option runs only that CLI and keeps the test" || bad "S16 retry: exit $rc ($(cat "$LAB/out"))"
conflict
rc=0; "$BIN/polyship" ship -C "$LAB/r.s1" -o review=off > "$LAB/out" 2>&1 || rc=$?
[ "$rc" = 6 ] && unmoved && open && [ "$(calls)" = 0 ] && grep -q 'rebase left open' "$LAB/out" &&
  ok "S16 review off without a selected CLI: hand conflict to caller" || bad "S16 conflict: exit $rc ($(tail -4 "$LAB/out"))"

# S17: failed commands and explicit refusals are terminal, regardless of their stdout.
repo
ship "$LAB/r.s1" STUB_REVIEW='echo "permission denied" >&2; echo REVIEW OK; exit 13'
[ "$rc" = 1 ] && unmoved && [ "$(calls)" = 1 ] && grep -q "permission denied" "$LAB/out" &&
  ok "S17 denied review: one attempt, target unmoved" || bad "S17 denied review: exit $rc"
conflict
ship "$LAB/r.s1" SHIP_REVIEW=0 STUB_CONFLICT='echo "CONFLICT BLOCKED: permission denied"'
[ "$rc" = 1 ] && unmoved && open && [ "$(calls)" = 1 ] && grep -q "CONFLICT BLOCKED" "$LAB/out" &&
  ok "S17 denied conflict: rebase stays open" || bad "S17 denied conflict: exit $rc"
conflict
ship "$LAB/r.s1" SHIP_AGENT=codex SHIP_MODEL='team-model' SHIP_EFFORT=low STUB_CONFLICT='echo "CONFLICT FIX: keep both"'
[ "$rc" = 6 ] && open && unmoved && [ "$(calls)" = 2 ] &&
  [ "$(grep -cxF 'codex exec --model team-model -c model_reasoning_effort="low" -' "$LAB/calls")" = 2 ] &&
  ok "S17 review and conflict use the same explicit options" || bad "S17 repeated options: exit $rc ($(tail -3 "$LAB/out"))"

# S18: the caller makes and commits the correction. A second ship reviews it again.
hooks
tip=$(git -C "$LAB/r.s1" rev-parse HEAD)
ship "$LAB/r.s1" SHIP_TEST= STUB_REVIEW='echo "REVIEW FIX: correct s1.txt"'
[ "$rc" = 6 ] && unmoved && [ ! -e "$LAB/pre" ] && [ "$(calls)" = 1 ] &&
  [ "$(git -C "$LAB/r.s1" rev-parse HEAD)" = "$tip" ] && [ -z "$(git -C "$LAB/r.s1" status --porcelain)" ] &&
  grep -q 'repeat the same ship command' "$LAB/out" && grep -q 'Read only' "$LAB/prompt" &&
  ok "S18 advice before tests, no writes or retries" || bad "S18 advice: exit $rc"
echo corrected >"$LAB/r.s1/s1.txt"
git -C "$LAB/r.s1" commit -qam 'Correct s1'
ship "$LAB/r.s1" SHIP_TEST=
[ "$rc" = 0 ] && [ "$(calls)" = 2 ] && [ "$(pre)" = "main " ] && grep -qx corrected "$LAB/r/s1.txt" &&
  ok "S18 caller's correction reviewed, tested and merged" || bad "S18 retry: exit $rc"
repo
ship "$LAB/r.s1" STUB_REVIEW='echo "OWNER DECISION NEEDED: red vs green"'
[ "$rc" = 3 ] && unmoved && ! open && ok "S18 owner decision at review" || bad "S18 decision: exit $rc"
for verdict in 'echo "REVIEW FIX:   "' 'echo "REVIEW FIX: edit"; echo prose' 'echo "REVIEW FIX: edit"; exit 6'; do
  ship "$LAB/r.s1" STUB_REVIEW="$verdict"
  [ "$rc" = 1 ] && unmoved && ok "S18 reject invalid advice or CLI failure ($verdict)" || bad "S18 $verdict: exit $rc"
done

# S19: check a committed edit, an unstaged edit to a conflicted file and an unexpected rebase completion.
repo
ship "$LAB/r.s1" STUB_REVIEW='echo wrong > s1.txt; git commit -qam wrong; echo REVIEW OK'
[ "$rc" = 1 ] && unmoved && grep -q 'changed HEAD' "$LAB/out" &&
  ok "S19 nested commit rejected" || bad "S19 nested commit: exit $rc"
conflict
ship "$LAB/r.s1" STUB_CONFLICT='echo wrong > f.txt; echo "CONFLICT FIX: keep both"'
[ "$rc" = 1 ] && unmoved && open && grep -q 'modified the conflict' "$LAB/out" &&
  ok "S19 unexpected conflict edit stopped" || bad "S19 conflict edit: exit $rc"
conflict
ship "$LAB/r.s1"
[ "$rc" = 1 ] && unmoved && ! open && grep -q 'modified the conflict' "$LAB/out" &&
  ok "S19 unexpected rebase completion stopped" || bad "S19 conflict completion: exit $rc"

# S20: a project can require a particular review without installing anything in Polyship.
repo
for objection in 'REVIEW BLOCKED: checklist unavailable' 'REVIEW FIX: missing test' 'OWNER DECISION NEEDED: A vs B'; do
  ship "$LAB/r.s1" SHIP_REVIEW_HOW='against docs/review-checklist.md' OBJECTION="$objection" \
    SHIP_TEST="touch '$LAB/unexpected'" STUB_REVIEW='echo "$OBJECTION"; echo "REVIEW OK"'
  [ "$rc" = 1 ] && unmoved && [ ! -e "$LAB/unexpected" ] &&
    grep -qF 'against docs/review-checklist.md' "$LAB/prompt" &&
    grep -qF 'conflicting review verdicts' "$LAB/out" &&
    ok "S20 conflicting verdicts stop before tests: $objection" || bad "S20 $objection: exit $rc"
done
ship "$LAB/r.s1" STUB_REVIEW='echo "The CLI handles REVIEW BLOCKED: correctly."; echo "REVIEW OK"'
[ "$rc" = 0 ] && landed s1.txt && ok "S20 ordinary prose accepted" || bad "S20 quoted text: exit $rc"

# A project adapter can require its own evidence independently of the model's answer.
repo
cat > "$LAB/bin/polyship-agent-project" <<'STUB'
#!/usr/bin/env bash
cat >/dev/null
echo "REVIEW OK"
test "$PROOF" = "$(git rev-parse HEAD)"
STUB
chmod +x "$LAB/bin/polyship-agent-project"
for proof in missing "$main0" "$(git -C "$LAB/r.s1" rev-parse HEAD)"; do
  rc=0
  PROOF="$proof" "$BIN/polyship" ship -C "$LAB/r.s1" -o agent=project -o 'review_how=with /review' \
    -o "test=touch '$LAB/project-tested'" > "$LAB/out" 2>&1 || rc=$?
  if [ "$proof" = missing ] || [ "$proof" = "$main0" ]; then
    [ "$rc" = 1 ] && unmoved && [ ! -e "$LAB/project-tested" ] ||
      bad "S20 adapter refused the review but ship continued: exit $rc"
  else
    [ "$rc" = 0 ] && landed s1.txt && [ -f "$LAB/project-tested" ] && grep -q 'review_how is text only' "$LAB/out" &&
      ok "S20 project adapter enforces its own evidence" || bad "S20 valid evidence: exit $rc"
  fi
done

# S21: replay the protocol without model calls. Keep event bodies out of logs.
call='{"type":"assistant","session_id":"s","message":{"content":[{"type":"tool_use","name":"Skill","id":"id1","input":{"skill":"docs:lint"}}]}}'
result='{"type":"user","session_id":"s","message":{"content":[{"type":"tool_result","tool_use_id":"id1","content":"private data"}]},"tool_use_result":{"success":true,"commandName":"docs:lint"}}'
final='{"type":"result","session_id":"s","subtype":"success","is_error":false,"result":"REVIEW OK"}'
reject_stream() {
  local reason=$1; shift
  if printf '%s\n' "$@" | perl "$BIN/review.pl" docs:lint s >"$LAB/answer" 2>"$LAB/error" || [ -s "$LAB/answer" ]; then
    bad "S21 accepted $reason"
  fi
}
reject_stream 'plain text' 'REVIEW OK'
reject_stream 'success without a call' "$final"
reject_stream 'replay' "${call/\"s\"/\"old\"}" "${result/\"s\"/\"old\"}" "${final/\"s\"/\"old\"}"
reject_stream 'missing result' "$call" "$final"
reject_stream 'different skill' "${call/docs:lint/docs:other}" "$result" "$final"
reject_stream 'wrong tool' "${call/Skill/Read}" "$result" "$final"
reject_stream 'mismatched ID' "$call" "${result/id1/id2}" "$final"
reject_stream 'mismatched session' "$call" "${result/\"s\"/\"other\"}" "$final"
reject_stream 'nested call' '{"parent_tool_use_id":"sub",'"${call#\{}" "$result" "$final"
reject_stream 'out of order' "$result" "$call" "$final"
reject_stream 'tool failed' "$call" "${result/true/false}" "$final"
reject_stream 'launch text without host confirmation' "$call" \
  '{"type":"user","session_id":"s","message":{"content":[{"type":"tool_result","tool_use_id":"id1","content":"Launching skill: docs:lint"}]}}' "$final"
reject_stream 'permission event contradicts success' "$call" \
  '{"type":"system","subtype":"permission_denied","session_id":"s","tool_use_id":"id1"}' "$result" "$final"
reject_stream 'different command' "$call" "${result/docs:lint/docs:other}" "$final"
reject_stream 'duplicate result' "$call" "$result" "$result" "$final"
reject_stream 'truncated stream' "$call" "$result"
reject_stream 'failed final result' "$call" "$result" "${final/false/true}"
reject_stream 'multiple finals' "$call" "$result" "$final" "$final"
reject_stream 'denied permission' "$call" "$result" '{"permission_denials":[{"tool_use_id":"id1"}],'"${final#\{}"
repo
printf '%s\n' "$call" "$result" "$final" | sed 's/"s"/"SESSION"/g' > "$LAB/events"
stream='sed "s/SESSION/$6/g" "$EVENTS"'
ship "$LAB/r.s1" SHIP_REVIEW_SKILL=docs:lint EVENTS="$LAB/events" STUB_REVIEW="$stream; exit 7"
[ "$rc" = 1 ] && unmoved && grep -q 'exit 7' "$LAB/out" || bad "S21 CLI error after proof: exit $rc"
ship "$LAB/r.s1" SHIP_REVIEW_SKILL=docs:lint EVENTS="$LAB/events" STUB_REVIEW="$stream; echo edit >> f.txt"
[ "$rc" = 1 ] && unmoved && grep -q 'uncommitted' "$LAB/out" || bad "S21 changed worktree: exit $rc"
repo
rc=0
STUB_REVIEW="$stream" EVENTS="$LAB/events" "$BIN/polyship" ship -C "$LAB/r.s1" -o agent=claude \
  -o review_skill=docs:lint -o 'review_how=against the style guide' -o model=chosen -o effort=low \
  -o "test=touch '$LAB/skill-tested'" > "$LAB/out" 2>&1 || rc=$?
[ "$rc" = 0 ] && landed s1.txt && [ -f "$LAB/skill-tested" ] &&
  grep -Eqx 'claude -p --verbose --output-format stream-json --session-id [a-f0-9-]{36} --model chosen --effort low' "$LAB/calls" &&
  grep -q '/docs:lint' "$LAB/prompt" && grep -q 'against the style guide' "$LAB/prompt" &&
  ! grep -q 'private data' "$LAB/out" && ok "S21 verified skill, CLI options, final answer only" ||
  bad "S21 expected verified review: exit $rc ($(tail -3 "$LAB/out"))"

# S22: stdout alone is insufficient, even when it includes the expected fields.
repo
cat > "$LAB/bin/polyship-agent-proof" <<'STUB'
#!/usr/bin/env bash
set -eu
[ "$SHIP_AGENT_RUN" = "$(git rev-parse --path-format=absolute --git-common-dir)" ] || exit 8
if [[ $(cat) == 'A rebase onto '* ]]; then
  [ -z "${SHIP_REVIEW_ID+x}${SHIP_REVIEW_HEAD+x}${SHIP_REVIEW_SKILL+x}" ] || exit 9
  echo 'CONFLICT FIX: preserve both'
  exit 0
fi
[ "$#" = 0 ] && [ "$SHIP_REVIEW_HEAD" = "$(git rev-parse HEAD)" ] && [ "$SHIP_REVIEW_SKILL" = lint ] || exit 7
proof="$SHIP_REVIEW_ID $SHIP_REVIEW_HEAD $SHIP_REVIEW_SKILL"
case $PROOF in
  stdout) echo "$proof" ;;
  missing) ;;
  stale) echo "old $SHIP_REVIEW_HEAD lint" >&3 ;;
  revision) echo "$SHIP_REVIEW_ID $(git rev-parse main) lint" >&3 ;;
  name) echo "$SHIP_REVIEW_ID $SHIP_REVIEW_HEAD other" >&3 ;;
  duplicate) printf '%s\n' "$proof" "$proof" >&3 ;;
  *) echo "$proof" >&3 ;;
esac
echo "${ANSWER:-REVIEW OK}"
exit "${ADAPTER_RC:-0}"
STUB
chmod +x "$LAB/bin/polyship-agent-proof"
for proof in missing stdout stale revision name duplicate; do
  ship "$LAB/r.s1" SHIP_REVIEW_SKILL=lint SHIP_AGENT=proof PROOF="$proof" SHIP_TEST="touch '$LAB/too-early'"
  [ "$rc" = 1 ] && unmoved && [ ! -e "$LAB/too-early" ] && grep -q 'invalid adapter proof' "$LAB/out" ||
    bad "S22 $proof evidence: exit $rc"
done
ship "$LAB/r.s1" SHIP_REVIEW_SKILL=lint SHIP_AGENT=proof PROOF=ok ADAPTER_RC=6
[ "$rc" = 1 ] && unmoved || bad "S22 adapter failed with valid proof: exit $rc"
ship "$LAB/r.s1" SHIP_REVIEW_SKILL=lint SHIP_AGENT=proof PROOF=ok ANSWER='REVIEW FIX: title'
[ "$rc" = 6 ] && unmoved || bad "S22 proof cannot override a finding: exit $rc"
ship "$LAB/r.s1" SHIP_REVIEW_SKILL=lint SHIP_AGENT=proof PROOF=ok
[ "$rc" = 0 ] && landed s1.txt && ok "S22 adapter proof and verdict required" || bad "S22 positive: exit $rc"
repo
echo branch > "$LAB/r.s1/f.txt"; git -C "$LAB/r.s1" commit -qam branch
echo base > "$LAB/r/f.txt"; git -C "$LAB/r" commit -qam base
ship "$LAB/r.s1" SHIP_REVIEW_SKILL=lint SHIP_AGENT=proof PROOF=ok
[ "$rc" = 6 ] && grep -q 'CONFLICT FIX: preserve both' "$LAB/out" &&
  ok "S22 skill proof applies only to review" || bad "S22 conflict advice: exit $rc"
exit $status
