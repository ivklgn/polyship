# shellcheck shell=bash
# shellcheck disable=SC2154 # here and target belong to the calling script
# One archive per CLI invocation. Only ship.sh explicitly passes its run to
# merge.sh. A new CLI inside a test or agent always starts with a clean slate.
log_dir=
log_full=
log_command=
log_common=
log_mode=off
log_outcome=merged
log_event() {
  [ -n "$log_dir" ] || return 0
  perl "$here/logs.pl" event "$log_common" "$log_dir" "$@" 9>&- ||
    echo "polyship: warning: cannot record $1 for ${log_dir##*-}" >&2
}
log_begin() {
  local cmd=$1 mode=${POLYSHIP_LOG_MODE:-off} ver=${POLYSHIP_RELEASE:-dev} wt
  unset POLYSHIP_LOG_MODE POLYSHIP_RELEASE
  [ "$mode" != off ] || return 0
  log_mode=$mode
  log_common=$(git rev-parse --path-format=absolute --git-common-dir) || return 0
  if [ "$cmd" = merge ] && [ -n "${POLYSHIP_PARENT_RUN:-}" ]; then
    log_dir=$POLYSHIP_PARENT_RUN
    unset POLYSHIP_PARENT_RUN
  else
    log_command=$cmd
    wt=$(git rev-parse --absolute-git-dir) || return 0
    if ! log_dir=$(perl "$here/logs.pl" start "$log_common" "$cmd" "$mode" "$$" "${wt##*/}" \
        "$(git symbolic-ref -q --short HEAD || echo HEAD)" "$target" "$ver"); then
      echo "polyship: warning: cannot start run archive in $log_common/polyship/logs" >&2
      log_mode=off
      log_dir=
      return 0
    fi
    echo "polyship: run ${log_dir##*-} ($mode)  $log_dir" >&2
  fi
  if [ "$mode" = full ]; then log_full=$log_dir; fi
}
log_finish() {
  [ -n "$log_command" ] || return 0
  log_event finish "$1" "$log_outcome"
}
# Never read another invocation's latest-run file into the archive. Select
# a private destination before running the stage, or fall back to legacy only.
stage_output() {
  stage_file="$logs/$1"
  if [ -n "$log_full" ]; then
    if (umask 077; set -C; : > "$log_full/$2"); then
      stage_file="$log_full/$2"
    else
      echo "polyship: warning: cannot archive $2" >&2
    fi
  fi
}
latest_output() {
  [ "$stage_file" = "$logs/$1" ] || cp "$stage_file" "$logs/$1" ||
    echo "polyship: warning: cannot update $logs/$1" >&2
}
# Merge diagnostics belong to the enclosing run, including conflict rounds.
run_merge() {
  POLYSHIP_PARENT_RUN=$log_dir POLYSHIP_LOG_MODE=$log_mode \
    POLYSHIP_ROUND=${round:-1} "$here/merge.sh"
}
