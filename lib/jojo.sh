jojo_names() {
  local IFS=,
  local -a stands=(star-platinum echoes crazy-diamond gold-experience stone-free
    silver-chariot hermit-purple heavens-door)
  printf '%s\n' "${stands[*]:0:$1}"
}

# App and TUI both pass the model as one argument to the stand's own CLI.
jojo_validate() {
  local kind="$1" model="$2"
  case "$kind" in
    codex|claude|opencode|gemini) ;;
    *) echo "JOJO: unsupported --kind '$kind'. Choose codex, claude, opencode or gemini." >&2; return 2 ;;
  esac
  if ! [[ "$model" =~ ^[a-zA-Z0-9][a-zA-Z0-9._:/+@-]*$ ]]; then
    echo 'JOJO: --jojo needs a model ID supported by the worker CLI.' >&2
    return 2
  fi
}

jojo_manifest() {
  local manifest="$1" model="$2" count="$3" controller="$4"
  printf '#jojo_model=%s\n#jojo_count=%s\n#jojo_controller=%s\n' \
    "$model" "$count" "$controller" >> "$manifest"
  printf 'JOJO:      本体负责核对和验收，替身使用 %s\n' "$model"
}

jojo_tasks() {
  local manifest="$1" name pane rest
  while IFS=$'\t' read -r name pane rest; do
    [[ ( "$name" == name && "$pane" == pane ) || "$name" == \#* ]] && continue
    cp "$SCRIPT_DIR/../templates/stand-task.md" "${manifest%/*}/$name-task.md"
    printf '  %s\n' "${manifest%/*}/$name-task.md"
  done < "$manifest"
  LC_ALL=C printf 'Fill in every task, then run: %q dispatch %q\n' "$SCRIPT_DIR/jojo.sh" "$manifest"
}
