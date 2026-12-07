# Sourced by polyship and ship.sh. Names outside the built-ins resolve only to
# explicitly installed polyship-agent-NAME executables. Never evaluate a command string.
resolve_agent() {
  local name=$1 path
  case "$name" in
    /*) path=$name ;;
    ''|*[!a-zA-Z0-9_-]*) return 1 ;;
    *) if declare -F "ship_agent_$name" >/dev/null; then
         printf '%s\n' "ship_agent_$name"; return
       fi
       path=$(type -P "polyship-agent-$name") || return 1 ;;
  esac
  [ -f "$path" ] && [ -x "$path" ] && printf '%s\n' "$path"
}

# Each adapter consumes one prompt and writes the answer on stdout. The model
# arguments are passed as an array by ship.sh. External adapters receive SHIP_MODEL.
ship_agent_claude() { claude -p --permission-mode bypassPermissions "$@"; }
ship_agent_codex() { codex exec --dangerously-bypass-approvals-and-sandbox "$@" -; }
ship_agent_opencode() {
  # A shared background server would give shell tools the server's environment
  # instead of this run's repository-specific SHIP_AGENT_RUN.
  opencode run --standalone --auto "$@"
}
ship_agent_agy() { agy --dangerously-skip-permissions "$@" --print "$(cat)"; }
ship_agent_copilot() { copilot --silent --allow-all-tools --no-ask-user "$@" -p "$(cat)"; }
ship_agent_gemini() { gemini --approval-mode yolo --output-format text "$@" -p "$(cat)"; }
ship_agent_grok() { grok --always-approve --output-format plain "$@" --single "$(cat)"; }
ship_agent_zcode() {
  if [ "$#" != 0 ]; then
    echo 'polyship: configure the model in ZCode, or use an OpenCode Z.AI model' >&2
    return 2
  fi
  zcode --cwd "$PWD" --mode yolo --output-format text --prompt "$(cat)"
}
