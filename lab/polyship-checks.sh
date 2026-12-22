#!/usr/bin/env bash
# Checks of the release flow and bin/polyship (.archcore/architecture/polyship-release.spec.md,
# .archcore/architecture/polyship-cli.spec.md) in a throwaway HOME. The releases are built by .github/scripts/package.sh
# from a copy of this checkout whose ship.sh and merge.sh are stubs that print their directory, env and arguments.
#
#   P1  package.sh: a bad tag refused; polyship.tar.gz with bin/, lab/recover.sh, VERSION; checksums.txt matches
#   P2  install.sh from a local release: the command in ~/.local/bin, the version directory, the PATH hint
#   P3  install.sh refuses a checksum mismatch and leaves the installed command as it was
#   P4  a second release switches the command; the old version directory stays; the run uses the real directory
#   P5  settings: -o reaches the scripts; a variable left in the caller's shell does not
#   P6  refusals, exit 2: unknown key, no '=', bad on/off, bad number, unknown command, extra argument, no worktree
#   P7  config: every key with value and source; on/off shown as given
#   P8  merge forwards wt flags; -C runs in that directory; check runs lab/recover.sh with BIN of the version
#   P9  packaged history in an empty repository
#   P10 failed updates preserve the working command and existing files
#
#   lab/polyship-checks.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
LAB=$(cd "$(mktemp -d /tmp/wt-polyship.XXXXXX)" && pwd -P); trap 'rm -rf "$LAB"' EXIT
status=0
ok() { echo "PASS $1"; }; bad() { echo "FAIL $1"; status=1; }
export HOME="$LAB/home" GIT_CONFIG_NOSYSTEM=1; unset XDG_DATA_HOME POLYSHIP_VERSION POLYSHIP_INSTALL_DIR; mkdir -p "$HOME"
git config --global user.email lab@example.com; git config --global user.name lab
data="$HOME/.local/share/polyship"; P="$HOME/.local/bin/polyship"

# a source tree: the real launcher and packaging, stub scripts
S="$LAB/src"; mkdir -p "$S/bin" "$S/lab" "$S/.github/scripts"
cp "$HERE/bin/polyship" "$HERE/bin/agents.sh" "$HERE/bin/review.pl" "$HERE/bin/lib.sh" "$HERE/bin/logs.sh" "$HERE/bin/logs.pl" "$S/bin/"; cp "$HERE/.github/scripts/package.sh" "$S/.github/scripts/"
cp "$HERE/README.md" "$HERE/LICENSE" "$S/"
for s in ship merge; do
  printf '#!/usr/bin/env bash\necho "dir=$(cd "$(dirname "$0")" && pwd)"\necho "pwd=$PWD"\nenv | grep -E "^(MERGE|SHIP)_" | sort\necho "args=$*"\n' > "$S/bin/$s.sh"
  chmod +x "$S/bin/$s.sh"
done
printf '#!/usr/bin/env bash\necho "PASS stub BIN=$BIN"\n' > "$S/lab/recover.sh"; chmod +x "$S/lab/recover.sh"
pkg() { "$S/.github/scripts/package.sh" "$1" "$LAB/rel/$1" > /dev/null 2>&1; }
inst() { (cd "$LAB" && PATH="/usr/bin:/bin:$(dirname "$(command -v git)")" POLYSHIP_BASE_URL="file://$LAB/rel/$1" sh "$HERE/install.sh") > "$LAB/inst.log" 2>&1; }

# --- P1 ----------------------------------------------------------------------------------------------
rc=0; pkg 0.2 || rc=$?; [ $rc != 0 ] && [ ! -e "$LAB/rel/0.2/polyship.tar.gz" ] && ok "P1 a bad tag is refused" || bad "P1 bad tag: exit $rc"
rc=0; pkg v0.2.0 || rc=$?
list=$(COPYFILE_DISABLE=1 tar -tzf "$LAB/rel/v0.2.0/polyship.tar.gz" 2>/dev/null | sed 's#^\./##' | grep -v -e '/$' -e '^$' | LC_ALL=C sort | tr '\n' ' ')
sum=$(cd "$LAB/rel/v0.2.0" && shasum -a 256 -c checksums.txt 2>&1)
[ $rc = 0 ] && [ "$list" = "LICENSE README.md VERSION bin/agents.sh bin/lib.sh bin/logs.pl bin/logs.sh bin/merge.sh bin/polyship bin/review.pl bin/ship.sh lab/recover.sh " ] && [ "$sum" = "polyship.tar.gz: OK" ] &&
  ok "P1 v0.2.0: the archive holds bin/, lab/recover.sh, VERSION; checksums.txt matches" || bad "P1 package: exit $rc, files: $list, sum: $sum"

readme=$(tar -xOzf "$LAB/rel/v0.2.0/polyship.tar.gz" ./README.md)
grep -qF 'https://github.com/ivklgn/polyship/blob/v0.2.0/INSTALL.md' <<< "$readme" &&
  grep -qF 'https://raw.githubusercontent.com/ivklgn/polyship/v0.2.0/docs/queue.svg' <<< "$readme" &&
  ! grep -Eq '\]\([a-zA-Z.]+[./]' <<< "$readme" &&
  ok "P1 packaged README links to the tag" || bad "P1 broken packaged README links"

# --- P2 ----------------------------------------------------------------------------------------------
rc=0; inst v0.2.0 || rc=$?
[ $rc = 0 ] && [ -L "$P" ] && [ "$("$P" --version)" = "polyship 0.2.0" ] && [ -f "$data/0.2.0/lab/recover.sh" ] &&
  ok "P2 install.sh: polyship 0.2.0 in ~/.local/bin, $data/0.2.0" || bad "P2 install: exit $rc ($(tail -2 "$LAB/inst.log" | tr '\n' ' '))"
grep -q 'Add .*/.local/bin to PATH' "$LAB/inst.log" && grep -qF '~/.zshrc' "$LAB/inst.log" &&
  grep -qxF "export PATH=\"$HOME/.local/bin:\$PATH\"" "$LAB/inst.log" && ok "P2 install.sh names the PATH line" || bad "P2 no PATH hint"

# --- P3 ----------------------------------------------------------------------------------------------
pkg v0.3.0; cp -R "$LAB/rel/v0.3.0" "$LAB/rel/broken"; echo junk >> "$LAB/rel/broken/polyship.tar.gz"
rc=0; inst broken || rc=$?
[ $rc = 1 ] && grep -q 'checksum mismatch' "$LAB/inst.log" && [ "$("$P" --version)" = "polyship 0.2.0" ] && [ ! -d "$data/0.3.0" ] &&
  ok "P3 a checksum mismatch: exit 1, polyship 0.2.0 kept" || bad "P3 mismatch: exit $rc, $("$P" --version)"

# --- P4 ----------------------------------------------------------------------------------------------
rc=0; inst v0.3.0 || rc=$?
[ $rc = 0 ] && [ "$("$P" --version)" = "polyship 0.3.0" ] && [ -d "$data/0.2.0" ] && ok "P4 v0.3.0 installed, 0.2.0 kept" || bad "P4 update: exit $rc, $("$P" --version)"
A="$LAB/adopter"; git init -q -b main "$A"; mkdir "$A/sub"
# here-strings: under pipefail a printf into grep -q fails when grep exits before printf is done (SIGPIPE)
out=$(cd "$A/sub" && "$P" ship 2>&1)
grep -qxF "dir=$data/0.3.0/bin" <<< "$out" && ok "P4 ship.sh runs from $data/0.3.0/bin" || bad "P4 run dir: $(head -1 <<< "$out")"
rc=0; inst v0.2.0 || rc=$?; [ $rc = 0 ] && [ "$("$P" --version)" = "polyship 0.2.0" ] && ok "P4 installing v0.2.0 again goes back to it" || bad "P4 back: exit $rc"
inst v0.3.0

# --- P5 ----------------------------------------------------------------------------------------------
out=$(cd "$A" && MERGE_PUSH=evil SHIP_REVIEW=0 "$P" ship -o push=origin -o review_how='with /x y' -o rounds=4 -o effort=medium 2>&1)
grep -qx MERGE_PUSH=origin <<< "$out" && grep -qx 'SHIP_REVIEW_HOW=with /x y' <<< "$out" && grep -qx SHIP_ROUNDS=4 <<< "$out" && grep -qx SHIP_EFFORT=medium <<< "$out" &&
  ok "P5 -o push, review_how, rounds, effort reach ship.sh" || bad "P5 flags: $out"
out=$(cd "$A" && MERGE_PUSH=evil SHIP_REVIEW=0 SHIP_AGENT=other set_SHIP_AGENT=claude set_SHIP_EFFORT=hidden SHIP_MODEL=ambient SHIP_EFFORT=ambient MERGE_PREPARE='touch x' MERGE_TESTED=abc "$P" ship 2>&1; MERGE_TESTED=abc "$P" merge -C "$A" 2>&1)
! grep -Eq '^(MERGE_PUSH|SHIP_REVIEW|SHIP_AGENT|SHIP_MODEL|SHIP_EFFORT|MERGE_PREPARE|MERGE_TESTED)=' <<< "$out" && ok "P5 ambient settings do not reach ship.sh" || bad "P5 env leak: $out"
out=$(cd "$A" && SHIP_REVIEW_SKILL=ambient set_SHIP_REVIEW_SKILL=ambient SHIP_REVIEW_ID=x SHIP_REVIEW_HEAD=y "$P" ship -o review=off 2>&1)
grep -qx SHIP_REVIEW=0 <<< "$out" && ! grep -q '^SHIP_REVIEW_' <<< "$out" &&
  ok "P5 review=off, proof settings cleared" || bad "P5 review: $out"
out=$("$P" ship -C "$A" -o review_skill=old -o review_skill=team:review -o agent=claude)
grep -qx SHIP_REVIEW_SKILL=team:review <<< "$out" && ok "P5 review_skill last flag wins" || bad "P5 skill: $out"

# --- P6 ----------------------------------------------------------------------------------------------
p6=ok
for a in "ship -o bogus=1" "ship -o logs=all" "logs --stage garbage" "ship -o push" "ship -o review=maybe" "ship -o rounds=0" "ship -o agent=gpt" "config -o agent=opencode -o effort=high" "config -o agent=zcode -o model=custom" "frobnicate" "ship extra" "ship -C $LAB/missing"; do
  rc=0; (cd "$A" && "$P" $a) >/dev/null 2>&1 || rc=$?; [ $rc = 2 ] || p6="$a: exit $rc"
done
mkdir "$LAB/plain"; rc=0; (cd "$LAB/plain" && "$P" ship) >/dev/null 2>&1 || rc=$?; [ $rc = 2 ] || p6="outside a worktree: exit $rc"
[ "$p6" = ok ] && ok "P6 refusals exit 2: unknown key, no '=', bad on/off, number, agent, command, argument, -C, no worktree" || bad "P6 $p6"
for name in '' /review 'review quick' 'run;exit' 'a::b' 'a:' '-x' $'x\ny'; do
  rc=0; "$P" config -o "review_skill=$name" >/dev/null 2>&1 || rc=$?
  [ "$rc" = 2 ] || bad "P6 invalid skill: $name"
done
for option in review=off agent=codex agent=opencode agent=gemini agent=agy agent=copilot agent=grok agent=zcode; do
  rc=0; "$P" config -o review_skill=review -o "$option" >/dev/null 2>&1 || rc=$?
  [ "$rc" = 2 ] || bad "P6 unsupported skill requirement: $option"
done
rc=0; "$P" merge -C "$A" -o review_skill=review >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] && ok "P6 required skill cannot bypass review via merge" || bad "P6 merge ignored review_skill"

# --- P7 ----------------------------------------------------------------------------------------------
out=$("$P" config -o review=off -o push=origin -o agent=codex -o model=provider/model -o effort=medium)
[ "$(grep -c '^CONFIG' <<< "$out")" = 13 ] &&
  grep -qxF $'CONFIG\tlogs\tsummary\tdefault' <<< "$out" &&
  grep -qxF $'CONFIG\treview\toff\tflag' <<< "$out" &&
  grep -qxF $'CONFIG\treview_skill\t\tdefault' <<< "$out" &&
  grep -qxF $'CONFIG\tpush\torigin\tflag' <<< "$out" &&
  grep -qxF $'CONFIG\trounds\t\tdefault' <<< "$out" &&
  grep -qxF $'CONFIG\tagent\tcodex\tflag' <<< "$out" &&
  grep -qxF $'CONFIG\tmodel\tprovider/model\tflag' <<< "$out" &&
  grep -qxF $'CONFIG\teffort\tmedium\tflag' <<< "$out" &&
  ok "P7 config: 13 keys, flag and default sources, review shown as off" || bad "P7 config: $out"

# --- P8 ----------------------------------------------------------------------------------------------
out=$(cd "$A" && "$P" merge -o push=origin --no-squash 2>&1)
grep -qxF 'args=--no-squash' <<< "$out" && grep -qxF MERGE_PUSH=origin <<< "$out" && ok "P8 merge: -o read, --no-squash forwarded" || bad "P8 merge: $out"
out=$("$P" ship -C "$A/sub" 2>&1); grep -qxF "pwd=$A/sub" <<< "$out" && ok "P8 -C runs in that directory" || bad "P8 -C: $out"
out=$("$P" check 2>&1); [ "$out" = "PASS stub BIN=$data/0.3.0/bin" ] && ok "P8 check: recover.sh with BIN of the version" || bad "P8 check: $out"

[ "$("$P" history -C "$A" --json)" = "[]" ] && ok "P9 packaged history reads a new repository" || bad "P9 history"
# --- P10 ---------------------------------------------------------------------------------------------
refused() {
  local rc=0
  inst "$1" || rc=$?
  [ "$rc" = 1 ] && ! grep -q '^Installed ' "$LAB/inst.log" &&
    [ "$(readlink "$P")" = "$data/0.3.0/bin/polyship" ] && [ "$("$P" --version)" = "polyship 0.3.0" ] &&
    ok "P10 $2" || bad "P10 $2 (exit $rc, $(tail -1 "$LAB/inst.log"))"
}
refused absent "download failure"
POLYSHIP_VERSION=v0.2.0 refused v0.3.0 "wrong version for a pinned release"

# These archives have correct checksums, so the installer must check the payload too.
pkg v1.0.0
for defect in missing verifier version launcher mode; do
  dest="$LAB/rel/$defect"
  mkdir -p "$dest/root"
  tar -xzf "$LAB/rel/v1.0.0/polyship.tar.gz" -C "$dest/root"
  case $defect in
    missing) rm "$dest/root/bin/logs.pl" ;;
    verifier) rm "$dest/root/bin/review.pl" ;;
    version) printf '1.0.0\ninvalid\n' > "$dest/root/VERSION" ;;
    launcher) printf '#!/bin/sh\nexit 1\n' > "$dest/root/bin/polyship" ;;
    mode) chmod -x "$dest/root/bin/merge.sh" ;;
  esac
  (cd "$dest" && tar -czf polyship.tar.gz -C root . && shasum -a 256 polyship.tar.gz > checksums.txt)
  refused "$defect" "invalid release ($defect)"
  [ ! -e "$data/1.0.0" ] || bad "P10 published a broken version directory"
done
# The last release before skill verification still installs without review.pl.
dest="$LAB/rel/verifier"
printf '0.6.3\n' > "$dest/root/VERSION"
(cd "$dest" && tar -czf polyship.tar.gz -C root . && shasum -a 256 polyship.tar.gz > checksums.txt)
POLYSHIP_VERSION=v0.6.3 POLYSHIP_INSTALL_DIR="$LAB/legacy" inst verifier &&
  [ "$("$LAB/legacy/polyship" --version)" = "polyship 0.6.3" ] &&
  ok "P10 rollback without review.pl" || bad "P10 rollback to v0.6.3"
echo changed >> "$data/0.2.0/bin/merge.sh"
refused v0.2.0 "modified copy on rollback"
rm "$data/0.2.0/bin/polyship"
refused v0.2.0 "missing launcher on rollback"
mkdir "$LAB/user bin"
echo keep > "$LAB/user bin/polyship"
POLYSHIP_INSTALL_DIR="$LAB/user bin" refused v0.3.0 "existing file"
grep -qx keep "$LAB/user bin/polyship" || bad "P10 overwrote another file"
mkdir -p "$LAB/dir/polyship"
POLYSHIP_INSTALL_DIR="$LAB/dir" refused v0.3.0 "existing directory"
[ -z "$(ls -A "$LAB/dir/polyship")" ] || bad "P10 left a link in another directory"
XDG_DATA_HOME="$LAB/data path" POLYSHIP_INSTALL_DIR="$LAB/custom bin" inst v1.0.0 &&
  [ "$("$LAB/custom bin/polyship" --version)" = "polyship 1.0.0" ] &&
  ok "P10 custom paths with spaces" || bad "P10 custom paths"

exit $status
