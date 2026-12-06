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

herdr() {
  command "${FANGYANG_HERDR_BIN:-${HERDR_BIN_PATH:-herdr}}" "$@"
}

fangyang_desktop_command() {
  local executable="$1"
  shift
  if command -v "$executable" >/dev/null 2>&1; then
    command "$executable" "$@"
  elif [[ -x "$HOME/.local/bin/$executable" ]]; then
    "$HOME/.local/bin/$executable" "$@"
  else
    printf 'Herdr App command %s not found. Set up herdr-app and hc in the App.\n' "$executable" >&2
    return 127
  fi
}
