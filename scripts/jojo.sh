#!/usr/bin/env bash
# The controller makes the review decision. Never run commands from a stand's report.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../lib/herdr-backend.sh"

usage() {
  cat <<'EOF'
Start with fanout.sh --jojo [MODEL] [--kind KIND] [--count N] [--tasks LIST].
Choose the stand model in chat first, or omit MODEL at a terminal to choose there.
Fill in the generated *-task.md files, then run from the controller:
  jojo.sh dispatch MANIFEST                  Send all unsent tasks
  jojo.sh status MANIFEST                    Show current briefs. Exit 0 only when all are accepted
  jojo.sh retry MANIFEST NAME "feedback"     Return one task to its stand (at most twice)
  jojo.sh accept MANIFEST NAME "evidence"    Record independent verification of this round
EOF
}

die() { printf 'JOJO: %s\n' "$*" >&2; exit 1; }
action="${1:-}"
case "$action" in
  -h|--help) usage; exit 0 ;;
  dispatch|status) [[ $# -eq 2 ]] || { usage >&2; exit 2; } ;;
  retry|accept) [[ $# -eq 4 && -n "$3" && "$4" =~ [^[:space:]] ]] || { usage >&2; exit 2; } ;;
  *) usage >&2; exit 2 ;;
esac

[[ -f "$2" ]] || die "manifest not found: $2"
dir="$(cd "$(dirname "$2")" && pwd -P)"
manifest="$dir/${2##*/}"
count="$(sed -n 's/^#jojo_count=//p' "$manifest")"
controller="$(sed -n 's/^#jojo_controller=//p' "$manifest")"
[[ "$count" =~ ^[1-8]$ && -n "$controller" ]] || die 'expected a JOJO manifest'
backend="$(fangyang_backend)"
if grep -qx '#backend=app' "$manifest"; then
  [[ "$backend" == app && "${HC_TERMINAL_ID:-}" == "$controller" ]] || die 'return to the original App controller'
  source "$SCRIPT_DIR/../lib/herdr-app.sh"
else
  [[ "$backend" == tui && "${HERDR_PANE_ID:-}" == "$controller" ]] || die 'return to the original TUI controller'
fi

# Resolve only recorded targets. A reused name, moved pane, shell, startup
# dialog or busy stand must never receive a task or an acceptance decision.
ready() {
  if [[ "$backend" == app ]]; then
    [[ "$terminal" != "$controller" ]] &&
      fangyang_app_location "$terminal" | jq -e --arg pane "$pane" --arg tab "$tab" --arg space "$space" \
        '. == {pane:$pane, tab:$tab, space:$space}' >/dev/null &&
      fangyang_app_terminal "$terminal" "$space" "$tab" | jq -e \
        '.state == "live" and (.status.app | length > 0) and (.status.state == "idle" or .status.state == "done")' >/dev/null
  else
    [[ "$pane" != "$controller" ]] &&
      herdr agent get "$name" | python3 -c 'import json, sys
a = json.load(sys.stdin)["result"]["agent"]
target = [a.get(k) for k in ("name", "pane_id", "tab_id", "workspace_id")]
sys.exit(0 if target == sys.argv[1:] and a["agent_status"] in ("idle", "done") else 1)' \
        "$name" "$pane" "$tab" "$space"
  fi
}

send_task() {
  local next="$1" feedback="$2" request="$base-r$1.request.md" report="$base-r$1.report.md" prompt
  [[ ! -e "$report" ]] || die "$name already has a report for round $next"
  # Reserve this round before sending so a repeated dispatch cannot enqueue it twice.
  (set -C; printf '%s\n' "$feedback" > "$request") || die "round $next already dispatched for $name"
  prompt="You are a JOJO stand. Read \"$task\" and \"$request\". Investigate, implement, test and fix failures within scope. Write a brief (risks or decisions, changes, tests, max 4 lines and 768 bytes), a blank line and full evidence to \"$report\". Do not commit, push, delegate or approve your work."
  if [[ "$backend" == app ]]; then
    fangyang_desktop_command hc send "$terminal" "$prompt"
  else
    herdr agent prompt "$name" "$prompt"
  fi || {
    rm -f "$request"
    die "send failed for $name. Inspect the pane before retrying."
  }
  printf '%s: sent round %s\n' "$name" "$next"
}

# Only show the first paragraph of this round's report. Drop an oversized
# line whole so even a very long UTF-8 log line cannot leak a partial character.
report_brief() {
  head -c 769 "$1" | LC_ALL=C awk '
    /^[[:space:]]*$/ || /^---[[:space:]]*$/ { exit }
    NR > 4 || (size += length($0) + 1) > 769 { print "  … [see report]"; exit }
    { gsub(/[[:cntrl:]]/, " "); print "  " $0 }
  '
}

# Validate the entire roster before sending anything. In particular, a partial
# launch must not silently shrink the number of reports needed for acceptance.
awk -F '\t' -v n="$count" -v backend="$backend" '
  NR == 1 { if ($1 != "name" || $2 != "pane") exit 1; next }
  /^#/ { next }
  NF != (backend == "app" ? 5 : 4) || !$2 || !$3 || !$4 || names[$1]++ || panes[$2]++ { exit 1 }
  $1 !~ /^[a-z][a-z0-9_-]*$/ || length($1) > 32 { exit 1 }
  backend == "app" && ($5 !~ /^t[a-z0-9]+$/ || terminals[$5]++) { exit 1 }
  { seen++ }
  END { if (seen != n) exit 1 }
' "$manifest" || die 'incomplete or invalid JOJO manifest'

accepted=0
found=0
target="${3:-}"
feedback="${4:-}"
passes=(check)
if [[ "$action" == dispatch ]]; then passes+=(send); fi
for phase in "${passes[@]}"; do
  while IFS=$'\t' read -r name pane tab space terminal <&3; do
    [[ "$name" == \#* || ( "$name" == name && "$pane" == pane ) ]] && continue
    [[ -z "$target" || "$name" == "$target" ]] || continue
    found=1
    base="$dir/$name"
    task="$base-task.md"
    round=-1
    while [[ -f "$base-r$((round + 1)).request.md" ]]; do round=$((round + 1)); done
    report="$base-r$round.report.md"
    case "$action" in
      dispatch)
        (( round < 0 )) || continue
        if ! grep -qs '[^[:space:]]' "$task" || grep -q 'TODO_JOJO' "$task"; then
          die "fill in $task before dispatch"
        fi
        ready || die "$name is not ready. Inspect its pane."
        if [[ "$phase" == send ]]; then send_task 0 'Complete the assignment in your task file.'; fi ;;
      status)
        if (( round < 0 )); then
          printf '%s: not sent\n' "$name"
        elif ! grep -qs '[^[:space:]]' "$report"; then
          printf '%s: awaiting report (round %s)\n' "$name" "$round"
        elif grep -qxs "Round $round" "$base.accepted.md"; then
          printf '%s: accepted (round %s)\n' "$name" "$round"
          accepted=$((accepted + 1))
        else
          printf '%s: review %s\n' "$name" "${report##*/}"
          report_brief "$report"
        fi ;;
      retry|accept)
        (( round >= 0 )) || die "$name has not received a task"
        [[ ! -e "$base.accepted.md" ]] || die "$name already accepted"
        ready || die "$name is not ready. Inspect its pane."
        if [[ "$action" == accept ]]; then
          grep -qs '[^[:space:]]' "$report" || die "missing report for round $round"
          (set -C; printf 'Round %s\n%s\n' "$round" "$feedback" > "$base.accepted.md")
        else
          (( round < 2 )) || die 'two retries exhausted. Report the outstanding gaps.'
          send_task "$((round + 1))" "$feedback"
        fi ;;
    esac
  done 3< "$manifest"
done
(( found )) || die "unknown stand: $target"
if [[ "$action" == status ]]; then
  printf 'Accepted: %s/%s\n' "$accepted" "$count"
  (( accepted == count ))
fi
