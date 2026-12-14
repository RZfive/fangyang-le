jojo_names() {
  local IFS=,
  local -a stands=(star-platinum echoes crazy-diamond gold-experience stone-free
    silver-chariot hermit-purple heavens-door)
  printf '%s\n' "${stands[*]:0:$1}"
}

# A bare --jojo defers the choice until the worker CLI is known. Keep rejecting
# option-like model IDs such as "--help" instead of forwarding them to a CLI.
jojo_needs_choice() {
  [[ $# == 1 || ( "$2" == --* && "$2" != --help ) ]]
}

# Only the selected ID goes to stdout. Never use a CLI's implicit model or
# silently take the first suggestion when the controller has no interactive UI.
jojo_resolve_model() {
  local kind="$1" model="$2" count="$3" choice item i=0 prompt='输入模型 ID'
  local -a models=()
  case "$kind" in
    codex|claude|opencode|gemini) ;;
    *) echo "JOJO: unsupported --kind '$kind'. Choose codex, claude, opencode or gemini." >&2; return 2 ;;
  esac
  if [[ "$model" == '?' ]]; then
    if [[ ! -t 0 ]]; then
      echo "JOJO: 请先在对话中让用户选择替身模型，再传 --kind $kind --jojo MODEL。尚未启动替身。" >&2
      return 2
    fi
    printf 'JOJO 沿用当前会话指挥和验收。为 %s 个 %s 替身选择模型。\n' "$count" "$kind" >&2
    if [[ -n "${FANGYANG_JOJO_MODELS:-}" ]]; then
      IFS=, read -r -a models <<< "$FANGYANG_JOJO_MODELS"
      for ((i = 0; i < ${#models[@]}; i++)); do
        read -r item <<< "${models[$i]}"
        models[$i]="$item"
        printf '  %s) %s\n' "$((i + 1))" "$item" >&2
      done
      prompt='输入序号或模型 ID'
    fi
    printf '%s（直接回车取消）> ' "$prompt" >&2
    if ! read -r choice || [[ -z "$choice" ]]; then
      echo 'JOJO: 已取消，尚未启动替身。' >&2
      return 2
    fi
    if (( i > 0 )) && [[ "$choice" =~ ^[0-9]+$ ]]; then
      if [[ "$choice" == 0* ]] || (( ${#choice} > ${#i} || choice > i )); then
        echo 'JOJO: 序号无效，尚未启动替身。' >&2
        return 2
      fi
      model="${models[$((choice - 1))]}"
    else
      model="$choice"
    fi
  fi
  if ! [[ "$model" =~ ^[a-zA-Z0-9][a-zA-Z0-9._:/+@-]*$ ]]; then
    echo 'JOJO: --jojo needs a model ID supported by the worker CLI.' >&2
    return 2
  fi
  printf '%s\n' "$model"
}

jojo_manifest() {
  local manifest="$1" model="$2" count="$3" controller="$4" kind="$5"
  printf '#jojo_model=%s\n#jojo_kind=%s\n#jojo_count=%s\n#jojo_controller=%s\n' \
    "$model" "$kind" "$count" "$controller" >> "$manifest"
  printf 'JOJO:      当前模型负责指挥和验收，%s 个替身使用 %s / %s\n' "$count" "$kind" "$model"
}

jojo_tasks() {
  local manifest="$1" name pane rest
  while IFS=$'\t' read -r name pane rest; do
    [[ ( "$name" == name && "$pane" == pane ) || "$name" == \#* ]] && continue
    cp "$SCRIPT_DIR/../templates/stand-task.md" "${manifest%/*}/$name-task.md"
  done < "$manifest"
  printf '填写清单同目录的 <name>-task.md，再运行 jojo.sh dispatch MANIFEST。\n'
}
