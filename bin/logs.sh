# shellcheck shell=bash
# shellcheck disable=SC2154 # ps_here, ps_gd, ps_round and ps_target belong to the caller
# Keep these names private. Bash exports a new value if the caller already
# exported a variable with the same name (for example a project's log_dir).
ps_run=
ps_full=
ps_command=
ps_common=
ps_mode=off
ps_outcome=merged
ps_tmp=
ps_writer=
ps_redirect=
log_event() {
  [ -n "$ps_run" ] || return 0
  perl "$ps_here/logs.pl" event "$ps_common" "$ps_run" "$@" 3>&- 4>&- 5>&- 7>&- 9>&- ||
    echo "polyship: warning: cannot record $1 for ${ps_run##*-}" >&2
}
log_begin() {
  local cmd=$1 mode=${POLYSHIP_LOG_MODE:-off} ver=${POLYSHIP_RELEASE:-dev} wt
  unset POLYSHIP_LOG_MODE POLYSHIP_RELEASE
  wt=$(git rev-parse --absolute-git-dir) || return 1
  if [ "$cmd" = merge ] && [ "$mode" != off ] && [ -n "${POLYSHIP_PARENT_RUN:-}" ]; then
    ps_run=$POLYSHIP_PARENT_RUN
    unset POLYSHIP_PARENT_RUN
  fi
  # The status channel also needs a private directory with archiving off.
  if ! ps_tmp=$(mktemp -d "$wt/.polyship.XXXXXXXX"); then
    echo "polyship: warning: cannot create private output directory" >&2
    [ "$cmd" = merge ] && return 0
    return 1
  fi
  exec 7>"$ps_tmp/owner"
  perl "$ps_here/logs.pl" scratch "$wt" || echo "polyship: warning: cannot clean old temporary files" >&2
  [ "$mode" != off ] || return 0
  ps_mode=$mode
  ps_common=$(git rev-parse --path-format=absolute --git-common-dir) || return 0
  if [ -z "$ps_run" ]; then
    # Perl locks the inherited file description before publishing this attempt.
    # Only the owner should keep it open across a long-running command.
    if ! ps_run=$(perl "$ps_here/logs.pl" start "$ps_common" "$cmd" "$mode" "$$" "$wt" \
        "$(git symbolic-ref -q --short HEAD || echo HEAD)" "$ps_target" "$ver" "$ps_tmp/owner"); then
      echo "polyship: warning: cannot start run archive in $ps_common/polyship/logs" >&2
      ps_mode=off
      ps_run=
      return 0
    fi
    ps_command=$cmd
  fi
  if [ "$mode" = full ]; then ps_full=$ps_run; fi
}
# Process substitution in Bash 3.2 is not waitable. One writer handles both
# streams. A separate end signal lets it drain even if a hook left a daemon.
log_capture() {
  local name=$1
  shift
  [ -z "$ps_full" ] || set -- "$@" "$ps_full/$name.log"
  if [ -n "$ps_tmp" ]; then
    if mkfifo "$ps_tmp/out" "$ps_tmp/err" "$ps_tmp/end" "$ps_tmp/ready"; then
      # Open both ends until the reader confirms startup. A failed reader
      # cannot strand the parent in a blocking FIFO open.
      exec 6<>"$ps_tmp/out" 8<>"$ps_tmp/err" 5<>"$ps_tmp/end" 9<>"$ps_tmp/ready"
      perl "$ps_here/logs.pl" capture "$@" 3<"$ps_tmp/out" 4<"$ps_tmp/err" 5<"$ps_tmp/end" 6>&- 7>&- 8>&- &
      ps_writer=$!
      local ready
      if read -r -t 5 ready <&9 && [ "$ready" = ready ]; then
        # A merge without a transcript only uses the timer. Leave its TTY intact.
        if [ "$#" -gt 0 ]; then
          exec 3>&1 4>&2 >"$ps_tmp/out" 2>"$ps_tmp/err"
          ps_redirect=1
        fi
      else
        kill "$ps_writer" 2>/dev/null || :
        ps_writer=
        exec 5>&-
      fi
      exec 6>&- 8>&- 9>&-
    fi
    [ -n "$ps_writer" ] || echo "polyship: warning: cannot capture output, continuing on the terminal" >&2
  fi
  if [ -n "$ps_command" ]; then
    echo "polyship: run ${ps_run##*-} ($ps_mode)  $ps_run" >&2
  fi
}
log_wait() {
  [ -z "$ps_writer" ] || printf '%s\n' "$1" >&5 || :
}
log_finish() {
  if [ -n "$ps_writer" ]; then
    if [ -n "$ps_redirect" ]; then exec 1>&3 2>&4 3>&- 4>&-; fi
    echo 'done' >&5
    exec 5>&-
    wait "$ps_writer" || echo "polyship: warning: incomplete output log" >&2
    if [ -f "$ps_tmp/ship.log" ] && [ ! "$ps_tmp/ship.log" -ef "$ps_gd/ship.log" ]; then
      mv -f "$ps_tmp/ship.log" "$ps_gd/ship.log" || echo "ship: warning: cannot update ship.log" >&2
    fi
  fi
  if [ -n "$ps_command" ]; then
    log_event finish "$1" "$ps_outcome"
  fi
  if [ -n "$ps_tmp" ]; then
    rm -rf "$ps_tmp"
    exec 7>&-
  fi
}
# The latest-run files are outputs only. Even without an archive, consume
# the private stage result before publishing a snapshot by atomic rename.
stage_output() {
  ps_stage="$ps_tmp/stage"
  if [ -n "$ps_full" ]; then
    if (umask 077; set -C; : > "$ps_full/$1"); then
      ps_stage="$ps_full/$1"
    else
      echo "polyship: warning: cannot archive $1" >&2
    fi
  fi
}
latest_output() {
  if [ "$ps_stage" != "$ps_tmp/stage" ]; then
    cp "$ps_stage" "$ps_tmp/stage" || { echo "polyship: warning: cannot copy $ps_stage" >&2; return 0; }
  fi
  mv -f "$ps_tmp/stage" "$ps_gd/$1" || echo "polyship: warning: cannot update $ps_gd/$1" >&2
}
run_merge() {
  POLYSHIP_PARENT_RUN=$ps_run POLYSHIP_LOG_MODE=$ps_mode \
    POLYSHIP_ROUND=${ps_round:-1} "$ps_here/merge.sh" 3>&- 4>&- 5>&- 7>&-
}
