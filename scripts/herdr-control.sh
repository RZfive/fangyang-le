#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../lib/herdr-backend.sh"

backend="$(fangyang_backend)"
case "${1:-backend}" in
  backend) printf '%s\n' "$backend" ;;
  --skill)
    if [[ "$backend" == app ]]; then
      fangyang_desktop_command herdr-app --skill
      printf '\n'
      fangyang_desktop_command hc --skill
    elif [[ "$backend" == tui ]]; then
      herdr --skill
    else
      printf 'No Herdr terminal identity. Run inside Herdr App or TUI; external TUI bootstrap is only done by fanout.sh.\n' >&2
      exit 2
    fi
    ;;
  *) printf 'Usage: herdr-control.sh [backend|--skill]\n' >&2; exit 2 ;;
esac
