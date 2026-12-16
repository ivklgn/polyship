# shellcheck shell=bash
# Sourced by polyship and ship.sh. This is the set of supported commands, not a
# preference order. Only an explicit choice may run a custom adapter.
builtin_agents=(agy claude codex copilot gemini grok opencode zcode)

agent_installed() {
  local path
  path=$(type -P "$1") && [ -f "$path" ] && [ -x "$path" ]
}

detect_agent() {
  local name
  local found=()
  for name in "${builtin_agents[@]}"; do
    if agent_installed "$name"; then found+=("$name"); fi
  done
  case ${#found[@]} in
    1) printf '%s\n' "${found[0]}" ;;
    0) echo "ship: no supported agent CLI on PATH. Install one or select an adapter with -o agent=NAME." >&2; return 2 ;;
    *)
      echo "ship: multiple agent CLIs on PATH. Use the project's reviewer or ask the user which CLI to use." >&2
      echo "Repeat the original command with one of these options added:" >&2
      printf '  -o agent=%s\n' "${found[@]}" >&2
      return 2 ;;
  esac
}

resolve_agent() {
  local name=$1 path builtin
  case "$name" in
    /*) path=$name ;;
    ''|*[!a-zA-Z0-9_-]*) return 1 ;;
    *) for builtin in "${builtin_agents[@]}"; do
         if [ "$name" = "$builtin" ]; then
           printf '%s\n' "ship_agent_$name"; return
         fi
       done
       path=$(type -P "polyship-agent-$name") || return 1 ;;
  esac
  [ -f "$path" ] && [ -x "$path" ] && printf '%s\n' "$path"
}

# Only translate explicit overrides. External adapters read the environment.
agent_options() {
  local name=$1 model=$2 effort=$3
  agent_args=()
  case "$name" in
    ship_agent_zcode)
      if [ -n "$model" ]; then
        echo 'polyship: zcode takes no model setting. Configure it in ZCode.' >&2; return 2
      fi ;;
    ship_agent_*) [ -z "$model" ] || agent_args=(--model "$model") ;;
    *) return 0 ;;
  esac
  [ -n "$effort" ] || return 0
  case "$name" in
    ship_agent_claude) agent_args+=(--effort "$effort") ;;
    ship_agent_codex) agent_args+=(-c "model_reasoning_effort=\"$effort\"") ;;
    *) echo "polyship: ${name#ship_agent_} takes no effort setting. Omit -o effort or use a custom adapter." >&2; return 2 ;;
  esac
}

# Each adapter consumes one prompt and writes the answer on stdout. The CLI
# controls its permissions, sandbox and model unless a model was requested.
ship_agent_claude() { claude -p "$@"; }
ship_agent_codex() { codex exec "$@" -; }
ship_agent_opencode() {
  # The private server inherits this run's repository-specific SHIP_AGENT_RUN.
  opencode run --standalone "$@"
}
ship_agent_agy() { agy "$@" --print "$(cat)"; }
ship_agent_copilot() { copilot --silent "$@" -p "$(cat)"; }
ship_agent_gemini() { gemini --output-format text "$@" -p "$(cat)"; }
ship_agent_grok() { grok --output-format plain "$@" --single "$(cat)"; }
ship_agent_zcode() { zcode --cwd "$PWD" --output-format text --prompt "$(cat)"; }
