fangyang_app_error() {
  printf 'Herdr App: %s\n' "$*" >&2
  return 2
}

fangyang_app_location() {
  fangyang_desktop_command herdr-app ls | jq -ce --arg terminal "$1" '
    [.spaces[] as $space | select($space.machine == null)
      | $space.tabs[] as $tab | $tab.terminals[]
      | select(.terminal == $terminal and (.pane | type) == "string" and .pane != "")
      | {space: $space.id, tab: $tab.id, pane}]
    | select(length == 1) | .[0]'
}

fangyang_app_terminal() {
  fangyang_desktop_command hc get --json "$1" | jq -ce --arg terminal "$1" --arg space "$2" --arg tab "$3" '
    select(.address == $terminal and .labels["herdr.space"] == $space and .labels["herdr.tab"] == $tab)'
}

fangyang_app_fanout() {
  local count=4 kind=auto label="" owner=主控 work=并行任务 cwd="$PWD" tasks="" tasks_dir=".fangyang"
  local option caller location space tab controller controller_kind worker_bin argv name used=" " index cols
  local reply terminal pane anchor direction manifest first_terminal
  local jojo_model=""
  local -a names=() top_panes=() launch=()

  while (( $# )); do
    option="$1"
    case "$option" in
      --count|--kind|--label|--owner|--work|--cwd|--tasks|--tasks-dir|--jojo)
        if [[ "$option" == --jojo ]] && jojo_needs_choice "$@"; then jojo_model='?'; shift; continue; fi
        [[ $# -ge 2 && -n "$2" ]] || { fangyang_app_error "$option needs a value"; return 2; }
        case "$option" in
          --count) count="$2" ;; --kind) kind="$2" ;; --label) label="$2" ;;
          --owner) owner="$2" ;; --work) work="$2" ;; --cwd) cwd="$2" ;;
          --tasks) tasks="$2" ;; --tasks-dir) tasks_dir="$2" ;;
          --jojo) jojo_model="$2" ;;
        esac
        shift 2 ;;
      --no-bootstrap|--no-controller-rename) shift ;;
      -h|--help)
        printf 'Usage (Herdr App): fanout.sh [--count N] [--kind KIND] [--label LABEL]\n'
        printf '  [--owner NAME] [--work TEXT] [--cwd PATH] [--tasks LIST] [--tasks-dir PATH]\n'
        printf '  [--jojo MODEL]  Run stands with this model (codex/claude/opencode/gemini).\n'
        printf '  [--jojo]        Choose before launch. FANGYANG_JOJO_MODELS lists optional comma-separated IDs.\n'
        return 0 ;;
      *) fangyang_app_error "unsupported fanout option $option; see fanout.sh --help"; return 2 ;;
    esac
  done

  [[ "$count" =~ ^[1-8]$ ]] || { fangyang_app_error '--count must be 1–8'; return 2; }
  if [[ -n "$jojo_model" && -z "$tasks" ]]; then tasks="$(jojo_names "$count")"; fi
  if [[ -n "$tasks" ]]; then
    [[ "$tasks" =~ ^[a-z][a-z0-9_-]*(,[a-z][a-z0-9_-]*)*$ ]] || {
      fangyang_app_error '--tasks must be a comma-separated list of ASCII slugs'; return 2;
    }
    IFS=, read -r -a names <<< "$tasks"
    [[ ${#names[@]} -eq $count ]] || { fangyang_app_error '--tasks must match --count'; return 2; }
    for name in "${names[@]}"; do
      [[ ${#name} -le 32 && "$used" != *" $name "* ]] || {
        fangyang_app_error "task name '$name' is too long or duplicated"; return 2;
      }
      used+="$name "
    done
  else
    for ((index = 1; index <= count; index++)); do names+=("worker-$index"); done
  fi
  cwd="$(cd "$cwd" && pwd -P)" || return 2
  case "$tasks_dir" in /*) ;; *) tasks_dir="$cwd/$tasks_dir" ;; esac
  if [[ -n "$jojo_model" ]]; then label="${label:-JOJO 替身 · $work}"; fi
  label="${label:-${owner}的羊圈 · ${work}}"

  caller="${HC_TERMINAL_ID:-}"
  [[ "$caller" =~ ^t[a-z0-9]+$ ]] || {
    fangyang_app_error 'no local HC_TERMINAL_ID; run in your own attached App pane'; return 2;
  }
  command -v jq >/dev/null || { fangyang_app_error 'jq is required for App control'; return 2; }
  location="$(fangyang_app_location "$caller")" || {
    fangyang_app_error "terminal $caller is not uniquely attached to a local App space; refusing to use focus or TUI"; return 2;
  }
  space="$(jq -er '.space' <<< "$location")"
  tab="$(jq -er '.tab' <<< "$location")"
  controller="$(fangyang_app_terminal "$caller" "$space" "$tab")" || {
    fangyang_app_error 'hc and herdr-app do not identify the same caller; check the core and App session'; return 2;
  }
  jq -e '.state == "live"' <<< "$controller" >/dev/null || {
    fangyang_app_error 'the caller terminal is no longer live'; return 2;
  }
  controller_kind="$(jq -er '.status.app | strings | select(length > 0)' <<< "$controller")" || {
    fangyang_app_error 'no agent in the caller pane; run fanout from the existing controller agent (Codex: codex --no-daemon)'; return 2;
  }
  if [[ "$kind" == auto ]]; then kind="$controller_kind"; fi
  [[ "$kind" =~ ^[a-z][a-z0-9_-]*$ ]] || { fangyang_app_error 'invalid agent kind'; return 2; }
  case "$kind" in
    claude-code) kind=claude ;;
    cursor) kind=agent ;;
  esac
  if [[ -n "$jojo_model" ]]; then
    jojo_model="$(jojo_resolve_model "$kind" "$jojo_model" "$count")" || return 2
  fi
  worker_bin="$(type -P "$kind")" || { fangyang_app_error "agent executable not on PATH: $kind"; return 2; }
  launch=("$worker_bin")
  if [[ "$kind" == codex ]]; then launch+=(--no-daemon); fi
  if [[ -n "$jojo_model" ]]; then launch+=(--model "$jojo_model"); fi
  argv="$(jq -cn --args '$ARGS.positional' -- /bin/bash -c 'cd -- "$1" && shift && exec "$@"' fangyang "$cwd" "${launch[@]}")"

  mkdir -p "$tasks_dir"
  tasks_dir="$(mktemp -d "$(cd "$tasks_dir" && pwd -P)/app.XXXXXX")"
  if [[ -e "$cwd/.git" ]] && ! grep -qs '^\.fangyang/$' "$cwd/.gitignore" 2>/dev/null; then
    printf '\n.fangyang/\n' >> "$cwd/.gitignore"
  fi
  manifest="$tasks_dir/agents.tsv"
  printf 'name\tpane\ttab\tworkspace\tterminal\n#backend=app\n' > "$manifest"
  if [[ -n "$jojo_model" ]]; then jojo_manifest "$manifest" "$jojo_model" "$count" "$caller" "$kind"; fi
  printf 'backend:   app\nworkspace: %s\nkind:      %s\nmanifest:  %s\n' "$space" "$kind" "$manifest"

  cols=$(( (count + 1) / 2 ))
  for ((index = 0; index < count; index++)); do
    if (( index == 0 )); then
      reply="$(fangyang_desktop_command herdr-app do tab.new --space "$space" --name "$label" --folder "$cwd" --argv "$argv" --focus false)" || return 1
    else
      if (( index < cols )); then
        anchor="${top_panes[$((index - 1))]}"; direction=right
      else
        anchor="${top_panes[$((index - cols))]}"; direction=down
      fi
      reply="$(fangyang_desktop_command herdr-app do pane.split --pane "$anchor" --direction "$direction" --argv "$argv")" || return 1
    fi
    terminal="$(jq -er '.terminal | strings | select(test("^t[a-z0-9]+$"))' <<< "$reply")" || {
      fangyang_app_error "unexpected launch reply; inspect the App before retrying: $reply"; return 2;
    }
    pane="$(jq -er '.pane | strings | select(length > 0)' <<< "$reply")" || return 2
    if (( index == 0 )); then
      tab="$(fangyang_app_location "$terminal" | jq -er --arg space "$space" --arg pane "$pane" 'select(.space == $space and .pane == $pane) | .tab')" || {
        fangyang_app_error "launched $terminal but could not confirm its App tab; inspect the App before retrying"; return 2;
      }
      first_terminal="$terminal"
      printf 'tab:       %s (%s)\n' "$label" "$tab"
    fi
    if (( index < cols )); then top_panes+=("$pane"); fi
    name="${names[$index]}"
    printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$pane" "$tab" "$space" "$terminal" >> "$manifest"
    if [[ -n "$jojo_model" ]]; then
      printf '  %-16s %s\n' "$name" "$terminal"
    else
      printf '  %-16s %s  %s\n' "$name" "$terminal" "$tasks_dir/$name-task.md"
    fi
  done

  if [[ -n "$jojo_model" ]]; then
    jojo_tasks "$manifest"
    return
  fi
  printf '\nWrite each task file before sending it. Inspect startup/trust dialogs with hc read.\n'
  LC_ALL=C printf '  hc send %q %q\n' "$first_terminal" "Read ${tasks_dir#"$cwd"/}/${names[0]}-task.md. Stay in scope. Do not commit."
  printf '  hc wait %s\n  hc read --lines 160 %s\n' "$first_terminal" "$first_terminal"
  LC_ALL=C printf '  %q --manifest %q\n' "$SCRIPT_DIR/harvest.sh" "$manifest"
}

fangyang_app_harvest() {
  local manifest="$1" wait_ms="$2" lines="$3" close="$4" close_tab="$5" status_only="${6:-0}"
  local name pane tab space terminal status info location unsafe=0 seen=0 seconds
  local -a panes=()
  [[ "$wait_ms" =~ ^[0-9]{1,9}$ && "$lines" =~ ^[0-9]{1,9}$ ]] || {
    fangyang_app_error '--wait and --lines must be nonnegative integers'; return 2;
  }
  command -v jq >/dev/null || { fangyang_app_error 'jq is required for App harvest'; return 2; }
  seconds=$(( (10#$wait_ms + 999) / 1000 ))
  while IFS=$'\t' read -r name pane tab space terminal; do
    [[ -z "$name" || "$name" == \#* || "$terminal" == terminal ]] && continue
    seen=1
    if ! [[ "$terminal" =~ ^t[a-z0-9]+$ && -n "$pane" && -n "$tab" && -n "$space" ]]; then
      fangyang_app_error "invalid manifest row for $name"; return 2
    fi
    if (( ! status_only )); then printf '\nagent: %s (%s)\n' "$name" "$terminal"; fi
    if ! info="$(fangyang_app_terminal "$terminal" "$space" "$tab")"; then
      printf 'Cannot verify %s in this core session. No panes will be closed.\n' "$terminal" >&2
      unsafe=1
      continue
    fi
    if (( seconds > 0 )) && [[ "$(jq -r '.state' <<< "$info")" == live ]]; then
      if (( status_only )); then
        fangyang_desktop_command hc wait --timeout "$seconds" "$terminal" >/dev/null ||
          printf '%s: wait failed or timed out\n' "$name" >&2
      else
        fangyang_desktop_command hc wait --timeout "$seconds" "$terminal" || true
      fi
      if ! info="$(fangyang_app_terminal "$terminal" "$space" "$tab")"; then
        unsafe=1; continue
      fi
    fi
    status="$(jq -r 'if .state == "finished" then "finished" else (.status.state // "unknown") end' <<< "$info")"
    if (( status_only )); then
      printf '%s: %s (%s)\n' "$name" "$status" "$terminal"
    else
      printf 'status: %s\n' "$status"
      fangyang_desktop_command hc read --lines "$lines" "$terminal" || unsafe=1
    fi
    if (( close || close_tab )) && [[ "$status" != finished ]]; then
      case "$status" in
        idle|done|blocked|error)
          if location="$(fangyang_app_location "$terminal")" && jq -e --arg pane "$pane" --arg tab "$tab" --arg space "$space" \
            '. == {pane: $pane, tab: $tab, space: $space}' <<< "$location" >/dev/null; then
            panes+=("$pane")
          else
            unsafe=1
          fi ;;
        *) unsafe=1 ;;
      esac
    fi
  done < "$manifest"

  (( seen )) || { fangyang_app_error 'manifest has no launched agents'; return 2; }
  if (( close || close_tab )); then
    if (( unsafe )); then
      printf 'No panes closed: at least one worker is active or could not be verified.\n' >&2
      return 1
    fi
    for pane in ${panes[@]+"${panes[@]}"}; do
      fangyang_desktop_command herdr-app do pane.close --pane "$pane" >/dev/null || return 1
      printf 'closed worker pane: %s\n' "$pane"
    done
  elif (( ! status_only )); then
    (export LC_ALL=C; printf '\nNo panes closed. After review and confirmation: %q --manifest %q --close-tab\n' "$SCRIPT_DIR/harvest.sh" "$manifest")
  fi
  return "$unsafe"
}
