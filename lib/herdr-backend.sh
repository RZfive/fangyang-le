fangyang_backend() {
  case "${FANGYANG_HERDR_BACKEND:-auto}" in
    auto)
      if [[ -n "${HC_TERMINAL_ID:-}" ]]; then
        printf 'app\n'
      elif [[ "${HERDR_ENV:-}" == 1 || -n "${HERDR_WORKSPACE_ID:-}" ]]; then
        printf 'tui\n'
      else
        printf 'external\n'
      fi
      ;;
    app|tui) printf '%s\n' "$FANGYANG_HERDR_BACKEND" ;;
    *) printf 'FANGYANG_HERDR_BACKEND must be auto, app, or tui.\n' >&2; return 2 ;;
  esac
}

# In Bash 3.2 with errexit, a failing `command` inside a function can exit
# the caller even in an if/|| guard. Keep that exit in the subshell.
herdr() (
  command "${FANGYANG_HERDR_BIN:-${HERDR_BIN_PATH:-herdr}}" "$@"
)

fangyang_tui_controller_kind() {
  local kind=""
  if [[ -n "${HERDR_PANE_ID:-}" ]]; then
    kind="$(herdr agent get "$HERDR_PANE_ID" 2>/dev/null | python3 -c 'import json, sys
agent = json.load(sys.stdin)["result"]["agent"]
print(agent.get("agent") or agent.get("agent_kind") or "")' 2>/dev/null)" || kind=""
  fi
  if [[ -z "$kind" ]]; then
    printf 'Herdr TUI: no agent in the caller pane; run from the existing controller agent.\n' >&2
    return 2
  fi
  printf '%s\n' "$kind"
}

fangyang_desktop_command() {
  local executable="$1"
  shift
  if command -v "$executable" >/dev/null 2>&1; then
    (command "$executable" "$@")
  elif [[ -x "$HOME/.local/bin/$executable" ]]; then
    "$HOME/.local/bin/$executable" "$@"
  else
    printf 'Herdr App command %s not found. Set up herdr-app and hc in the App.\n' "$executable" >&2
    return 127
  fi
}
