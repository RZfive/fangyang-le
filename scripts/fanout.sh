#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../lib/herdr-backend.sh"
source "$SCRIPT_DIR/../lib/jojo.sh"

BACKEND="$(fangyang_backend)"
if [[ "$BACKEND" == app ]]; then
  source "$SCRIPT_DIR/../lib/herdr-app.sh"
  fangyang_app_fanout "$@"
  exit
fi

COUNT=4
KIND=auto
JOJO_MODEL=""
LABEL=""
LABEL_EXPLICIT=0
CWD="$PWD"
PREFIX="worker"
OWNER=""

WORK=""
TASKS=""
FOCUS=0
WORKSPACE="${HERDR_WORKSPACE_ID:-}"
WORKSPACE_EXPLICIT=0
NEW_WORKSPACE_LABEL=""
TASKS_DIR=""
IN_TAB=0
BOOTSTRAP=1
# 界王拳层级关联：Manager/Worker 的父级和一线根角色。
DBZ_PARENT=""
DBZ_ROOT=""
NO_CONTROLLER_RENAME=0


usage() {
  cat <<'EOF'
Usage: fanout.sh [options]

Create a herdr tab with a 2-row agent grid and start agents in every pane.

Options:
  --count N        Number of agents, 2-8 (1-8 for JOJO, default: 4)
  --kind KIND      Agent kind; "auto" = same kind as this pane's agent,
                   e.g. claude spawns claude, opencode spawns opencode (default: auto)
  --jojo MODEL     Pin the worker model for 1–8 stands (codex/claude/opencode/gemini).
  --jojo           Choose it interactively before launch. Optional comma-separated
                   FANGYANG_JOJO_MODELS lists choices. The current agent directs and reviews.
  --label LABEL    Tab label (default: "<owner>的羊圈 · <work>"); the controller's
                   own tab is renamed to "<owner> · <work>" to pair with it
                   (the original label is recorded in the manifest and restored
                   by harvest --close-tab). Under --dbz-tier an explicit
                   --label wins over the auto parent-chain label (use this to
                   put every Manager in one shared HQ tab)
  --owner NAME     Controller name (default: auto — a random western cowboy
                   name like 夜枭/响尾蛇/孤星客, unique in this workspace; a
                   name already on this tab is reused). The pen is named
                   "<owner>的羊圈 · <work>", the controller's tab "<owner> · <work>"
  --work TEXT      What the group is working on (default: 并行任务)
  --tasks LIST     Comma-separated agent names, e.g. lsp,ui,bench; each is
                   auto-prefixed with the controller's ASCII slug (夜枭 -> night-owl-lsp;
                   herdr only accepts lowercase ASCII agent names) so flocks
                   sharing one workspace/repo never mix, with -2/-3 suffixes on
                   exact-name collisions
  --cwd PATH       Working directory for the tab (default: current directory)
  --new-workspace LABEL
                   Create a dedicated TUI workspace and use its first tab
                   for the workers; cannot combine with --workspace or --in-tab
  --no-bootstrap   Require a TUI pane or explicit --workspace outside Herdr
  --tasks-dir PATH Directory for task files + manifest (default: <cwd>/.fangyang).
                   A relative PATH is resolved against --cwd, never against the
                   caller's PWD, so a sub-level manager always writes task files
                   into the pen it was told to use. Keeping task files inside the
                   repo avoids per-agent /tmp permission prompts; the directory is
                   auto-added to .gitignore when possible.
  --prefix NAME    Fallback agent name base (default: worker; also owner-prefixed)
  --in-tab         Grow the flock INSIDE the caller's current tab: workers become
                   sibling panes next to the caller's own pane (the caller keeps
                   its pane) instead of opening a new tab. This is how a Manager
                   stacks its own Workers without leaving its own tab. The
                   manifest records "#mode=in-tab" and harvest --close-tab then
                   closes only the worker panes, never the Manager's tab.
  --focus          Focus the new tab after creation
  --no-controller-rename
                   Do not rename the caller's tab. kaio-ken Managers must pass
                   this: they fan out from the shared 指挥部 HQ tab, whose label
                   belongs to everyone and must never become "<owner> · <work>".
                   (fanout additionally refuses to rename any caller tab whose
                   label contains 指挥部, so a forgotten flag stays harmless)
  --dbz-tier TIER  界王拳专用命名：manager 用二线角色、worker 用三线角色。
                   仅界王拳传此参数；普通放羊继续使用西部牛仔命名。
  --dbz-owner NAME 界王拳当前角色名：Manager 传一线主角，Worker 传所属 Manager。
  --dbz-parent NAME
                   界王拳直接上级角色 slug（Worker 名称会带此前缀）。
  --dbz-root NAME  界王拳一线主角 slug，用于 workspace/Tab/manifest 追溯。
                   worker tier 必传，且不得等于 --dbz-owner（所属 Manager），
                   否则 exit 2（防「18号·18号的界王拳」双写标签）。
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --count) COUNT="$2"; shift 2 ;;
    --kind) KIND="$2"; shift 2 ;;
    --jojo)
      if jojo_needs_choice "$@"; then JOJO_MODEL='?'; shift; continue; fi
      [[ -n "$2" ]] || { echo '--jojo needs a model ID.' >&2; exit 2; }
      JOJO_MODEL="$2"; shift 2 ;;
    --label) LABEL="$2"; LABEL_EXPLICIT=1; shift 2 ;;
    --owner) OWNER="$2"; shift 2 ;;
    --work) WORK="$2"; shift 2 ;;
    --cwd) CWD="$2"; shift 2 ;;
    --tasks) TASKS="$2"; shift 2 ;;
    --tasks-dir) TASKS_DIR="$2"; shift 2 ;;
    --prefix) PREFIX="$2"; shift 2 ;;

    --focus) FOCUS=1; shift ;;

    --no-controller-rename) NO_CONTROLLER_RENAME=1; shift ;;
    --in-tab) IN_TAB=1; shift ;;
    --dbz-tier) DBZ_TIER="$2"; shift 2 ;;
    --dbz-owner) DBZ_OWNER="$2"; shift 2 ;;
    --dbz-parent) DBZ_PARENT="$2"; shift 2 ;;
    --dbz-root) DBZ_ROOT="$2"; shift 2 ;;
    --workspace) WORKSPACE="$2"; WORKSPACE_EXPLICIT=1; shift 2 ;;
    --new-workspace)
      [[ $# -ge 2 && -n "$2" ]] || { echo '--new-workspace needs a label.' >&2; exit 2; }
      NEW_WORKSPACE_LABEL="$2"; shift 2 ;;

    --no-bootstrap) BOOTSTRAP=0; shift ;;

    *) echo "Unknown option: $1" >&2; usage; exit 2 ;;
  esac
done
DBZ_TIER="${DBZ_TIER:-}"
DBZ_OWNER="${DBZ_OWNER:-}"
DBZ_PARENT="${DBZ_PARENT:-}"
DBZ_ROOT="${DBZ_ROOT:-}"
DBZ_OWNER_SLUG=""
DBZ_PARENT_SLUG=""
DBZ_ROOT_SLUG=""
DBZ_PARENT_DISPLAY=""
DBZ_ROOT_DISPLAY=""

if [[ -n "$DBZ_TIER" ]]; then
  source "$SCRIPT_DIR/../lib/dbz-characters.sh"
  # 接受中文角色名或已经规范化的 ASCII slug，统一在 manifest 里记录 slug。
  dbz_normalize_slug() {
    local value="$1" normalized=""
    normalized="$(dbz_agent_slug "$value" 2>/dev/null || true)"
    [[ -n "$normalized" ]] || return 1
    printf '%s' "$normalized"
  }
  if [[ "$DBZ_TIER" != "manager" && "$DBZ_TIER" != "worker" ]]; then
    echo "--dbz-tier must be manager or worker" >&2
    exit 2
  fi
  if [[ -z "$DBZ_OWNER" ]]; then
    echo "--dbz-owner is required with --dbz-tier" >&2
    exit 2
  fi
  if ! DBZ_OWNER_SLUG="$(dbz_normalize_slug "$DBZ_OWNER")"; then
    echo "--dbz-owner must be a known DBZ character or ASCII slug" >&2
    exit 2
  fi
  if [[ -n "$DBZ_ROOT" ]]; then
    if ! DBZ_ROOT_SLUG="$(dbz_normalize_slug "$DBZ_ROOT")"; then
      echo "--dbz-root must be a known DBZ character or ASCII slug" >&2
      exit 2
    fi
  else
    DBZ_ROOT_SLUG="$DBZ_OWNER_SLUG"
  fi
  # 界王拳 Worker 层的一线 root 永远不等于所属 Manager：漏传 --dbz-root（回退
  # 成 owner 自身）或把 Manager 自己传成 root，都会生成「18号·18号的界王拳」
  # 这类双写标签与错误追溯链，直接拒绝而不是静默产出错误命名。
  if [[ "$DBZ_TIER" == "worker" && "$DBZ_ROOT_SLUG" == "$DBZ_OWNER_SLUG" ]]; then
    echo "--dbz-tier worker requires --dbz-root <一线主角 slug>, distinct from --dbz-owner (the Manager)." >&2
    echo "got root == owner ('$DBZ_OWNER'); pass e.g. --dbz-root goku (孙悟空)." >&2
    exit 2
  fi
  if [[ -n "$DBZ_PARENT" ]]; then
    if ! DBZ_PARENT_SLUG="$(dbz_normalize_slug "$DBZ_PARENT")"; then
      echo "--dbz-parent must be a known DBZ character or ASCII slug" >&2
      exit 2
    fi
  elif [[ "$DBZ_TIER" == "worker" ]]; then
    DBZ_PARENT_SLUG="$DBZ_OWNER_SLUG"
  else
    DBZ_PARENT_SLUG="$DBZ_ROOT_SLUG"
  fi
  DBZ_ROOT_DISPLAY="$(dbz_agent_display_name "$DBZ_ROOT_SLUG")"
  DBZ_PARENT_DISPLAY="$(dbz_agent_display_name "$DBZ_PARENT_SLUG")"
fi

if [[ ! -d "$CWD" ]]; then
  echo "--cwd is not a directory: $CWD" >&2
  exit 2
fi
# Absolute cwd: every downstream path (task dir, manifest, prompts) becomes
# independent of the caller's PWD, which is what a sub-level manager needs.
CWD="$(cd "$CWD" && pwd)"
WORK="${WORK:-并行任务}"
if [[ -n "$JOJO_MODEL" ]]; then
  if [[ "$BACKEND" != tui || -z "${HERDR_WORKSPACE_ID:-}" || -n "$DBZ_TIER" ]]; then
    echo 'JOJO needs an existing controller. Run inside its pane without --dbz-tier.' >&2
    exit 2
  fi
  [[ "$COUNT" =~ ^[1-8]$ ]] || { echo 'JOJO: --count must be 1–8.' >&2; exit 2; }
  LABEL="${LABEL:-JOJO 替身 · $WORK}"
  if [[ -z "$TASKS" ]]; then TASKS="$(jojo_names "$COUNT")"; fi
  NO_CONTROLLER_RENAME=1
fi

if [[ -n "$NEW_WORKSPACE_LABEL" ]] && (( WORKSPACE_EXPLICIT || IN_TAB )); then
  echo '--new-workspace cannot be combined with --workspace or --in-tab.' >&2
  exit 2
fi
if (( IN_TAB == 1 )); then
  if [[ -z "${HERDR_PANE_ID:-}" || -z "${HERDR_TAB_ID:-}" ]]; then
    echo "--in-tab needs a herdr pane: HERDR_PANE_ID/HERDR_TAB_ID are unset." >&2
    echo "Run it from the manager's own pane (inside herdr)." >&2
    exit 2
  fi
fi
TASK_NAMES=()
if [[ -n "$TASKS" ]]; then
  IFS=',' read -r -a TASK_NAMES <<< "$TASKS"
  if (( ${#TASK_NAMES[@]} != COUNT )); then
    echo "--tasks must contain exactly $COUNT names (got ${#TASK_NAMES[@]})" >&2
    exit 2
  fi
fi

json_get() {
  python3 -c 'import json,sys
obj=json.load(sys.stdin)
cur=obj
for key in sys.argv[1:]:
    cur=cur[key]
print(cur)' "$@"
}

# Rule 4: give the controller a western cowboy name and pair its tab with the pen.
# Pens are "<owner>的羊圈 · <work>" and controllers are "<owner> · <work>" so
# parallel controllers are easy to tell apart at a glance.
WESTERN_NAMES=(
  孤星客 响尾蛇 夜枭 快枪手 荒野狼 金马刺 龙卷风 铁蹄 尘暴 仙人掌
  野玫瑰 蓝靴 老警长 赏金客 风滚草 白鬃马 牧羊犬 烈酒 双枪 荒漠之鹰
  星尘 响雷 野牛比尔 峡谷回声
)

# herdr agent names must be ASCII lowercase [a-z][a-z0-9_-]{0,31}. Tabs and
# labels keep the Chinese owner name; agent names use an ASCII slug prefix so
# `herdr agent start` never fails with invalid_agent_name. bash-3.2 safe: no
# assoc arrays, no ${var,,}.
western_slug() {
  case "$1" in
    孤星客) printf 'lone-star' ;;
    响尾蛇) printf 'rattler' ;;
    夜枭) printf 'night-owl' ;;
    快枪手) printf 'quick-shot' ;;
    荒野狼) printf 'dust-wolf' ;;
    金马刺) printf 'gold-spur' ;;
    龙卷风) printf 'tornado' ;;
    铁蹄) printf 'iron-hoof' ;;
    尘暴) printf 'dust-storm' ;;
    仙人掌) printf 'cactus' ;;
    野玫瑰) printf 'wild-rose' ;;
    蓝靴) printf 'blue-boots' ;;
    老警长) printf 'old-sheriff' ;;
    赏金客) printf 'bounty-hunter' ;;
    风滚草) printf 'tumbleweed' ;;
    白鬃马) printf 'white-mane' ;;
    牧羊犬) printf 'shepherd' ;;
    烈酒) printf 'firewater' ;;
    双枪) printf 'twin-guns' ;;
    荒漠之鹰) printf 'desert-eagle' ;;
    星尘) printf 'stardust' ;;
    响雷) printf 'thunder' ;;
    野牛比尔) printf 'buffalo-bill' ;;
    峡谷回声) printf 'canyon-echo' ;;
    *) return 1 ;;
  esac
}

# Walks the string BYTE-WISE and never consults the locale. A pure-Chinese name
# therefore yields an EMPTY slug instead of a constant placeholder, so callers
# must pass a fallback through slug_or; the old behaviour collapsed every
# Chinese task name in one flock onto the same agent name.
ascii_slug() {
  local s out ch j
  s="$(printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
  out=""
  for ((j = 0; j < ${#s}; j++)); do
    ch="${s:j:1}"
    case "$ch" in
      [a-z0-9]) out+="$ch" ;;
      ' '|-|_|.|/|:|=|,) out+="-" ;;
      *) ;;                      # high byte of a multibyte char: drop
    esac
  done
  while [[ "$out" == *--* ]]; do out="${out//--/-}"; done
  out="${out#-}"
  out="${out%-}"
  printf '%s' "${out:0:32}"
}

slug_or() {
  # $1 = text, $2 = fallback used when the text has no ASCII alphanumerics
  local s
  s="$(ascii_slug "$1")"
  printf '%s' "${s:-$2}"
}

owner_agent_prefix() {
  local slug
  if slug="$(western_slug "$1")"; then
    printf '%s' "$slug"
  else
    slug_or "$1" herd
  fi
}

pick_western_owner() {
  # $1 = current label of the controller's tab ("" when not in a herdr tab)
  # $2 = space-joined labels of all tabs in the workspace ("" on failure)
  # 1) a western name already on this tab is kept (second fold, same name)
  # 2) otherwise pick at random, skipping names used by other tabs here
  local cur="$1" labels="$2" name
  for name in "${WESTERN_NAMES[@]}"; do
    if [[ "$cur" == "$name" || "$cur" == "$name · "* ]]; then
      printf '%s' "$name"
      return 0
    fi
  done
  local -a pool=()
  for name in "${WESTERN_NAMES[@]}"; do
    [[ "$labels" == *"$name"* ]] || pool+=("$name")
  done
  if (( ${#pool[@]} == 0 )); then
    pool=("${WESTERN_NAMES[@]}")
  fi
  printf '%s' "${pool[$((RANDOM % ${#pool[@]}))]}"
}

# Rule 1: sheep stay in the controller's own workspace.
# Never fall back to the "focused" workspace — focus may point at another
# controller's sheepfold, which would silently cross workspaces.
EXTERNAL=0
SELF_KIND=""
if [[ "$BACKEND" == tui ]]; then
  SELF_KIND="$(fangyang_tui_controller_kind)" || exit 2
fi
if [[ -z "$WORKSPACE" ]]; then
  if [[ "$BACKEND" == external ]] && (( BOOTSTRAP == 1 )); then
    # External fanout: no herdr pane, no workspace. Bootstrap the environment
    # (install CLI + start headless server), pick the owner early, and create
    # a dedicated ranch workspace — never the focused one, never a shared one.
    EXTERNAL=1
    "$SCRIPT_DIR/ensure-herdr.sh"
    if [[ -z "$OWNER" || "$OWNER" == "auto" ]]; then
      if [[ -n "$DBZ_TIER" ]]; then
        OWNER="$DBZ_OWNER"
        if [[ "$DBZ_TIER" == "manager" ]]; then
          OWNER_SRC="界王拳一线主角（external bootstrap）"
        else
          OWNER_SRC="界王拳二线战士（external bootstrap）"
        fi
      else
        OWNER="$(pick_western_owner "" "")"
        OWNER_SRC="western, external bootstrap"
      fi
    fi
    if [[ -z "$NEW_WORKSPACE_LABEL" ]]; then
      NEW_WORKSPACE_LABEL="${OWNER}的牧场 · ${WORK}"
      if [[ "$DBZ_TIER" == "manager" ]]; then
        NEW_WORKSPACE_LABEL="${OWNER}的界王拳 · ${WORK}"
      fi
    fi
  else
    echo "Not running inside a herdr pane (HERDR_WORKSPACE_ID is unset) and --no-bootstrap was given." >&2
    echo "Run fanout.sh from the controller's pane, or drop --no-bootstrap to let it install herdr," >&2
    echo "start the headless server, and create a dedicated ranch workspace automatically." >&2
    exit 2
  fi
fi
if [[ -n "${HERDR_WORKSPACE_ID:-}" && "$WORKSPACE" != "$HERDR_WORKSPACE_ID" ]]; then
  echo "WARNING: --workspace '$WORKSPACE' differs from this pane's workspace '$HERDR_WORKSPACE_ID'." >&2
  echo "WARNING: cross-workspace fanout — these sheep will NOT stay in the controller's workspace." >&2
fi

# Rule 2: spawn the same agent kind as the controller.
# claude spawns claude, opencode spawns opencode, codex spawns codex.
KIND_AUTO=0
if [[ -z "$KIND" || "$KIND" == "auto" ]]; then
  KIND_AUTO=1
  if (( EXTERNAL == 1 )); then
    # Outside herdr there is no controller agent to copy. Sniff common agent
    # environment markers, then default to claude (the skill's primary target).
    if [[ -n "${CLAUDECODE:-}${CLAUDE_CODE_ENTRYPOINT:-}" ]]; then SELF_KIND="claude"
    elif [[ -n "${CODEX_HOME:-}" || -n "${CODEX_SANDBOX:-}" ]]; then SELF_KIND="codex"
    elif [[ -n "${OPENCODE_BIN:-}" || -n "${OPENCODE_CONFIG_DIR:-}" ]]; then SELF_KIND="opencode"
    else SELF_KIND="claude"; fi
  fi
  if [[ -z "$SELF_KIND" ]]; then
    echo "Could not detect this pane's agent kind (is the controller a recognized herdr agent?)." >&2
    echo "Pass --kind explicitly, e.g. --kind claude / --kind opencode / --kind codex." >&2
    exit 2
  fi
  KIND="$SELF_KIND"
fi
if [[ -n "$JOJO_MODEL" ]]; then
  JOJO_MODEL="$(jojo_resolve_model "$KIND" "$JOJO_MODEL" "$COUNT")" || exit 2
fi

# Rule 3: task files live INSIDE the repo (cwd), not /tmp.
# Agents prompt for permission on paths outside their cwd; keeping task files
# under <cwd>/.fangyang makes fanout painless to start — zero permission dialogs.
if [[ -z "$TASKS_DIR" ]]; then
  TASKS_DIR="$CWD/.fangyang"
elif [[ -n "$JOJO_MODEL" && "$TASKS_DIR" != /* ]]; then
  TASKS_DIR="$CWD/$TASKS_DIR"
fi
mkdir -p "$TASKS_DIR"
# Resolve a relative --tasks-dir against --cwd (never the caller's PWD).
TASKS_DIR="$(cd "$TASKS_DIR" && pwd)"
if [[ -n "$JOJO_MODEL" ]]; then
  TASKS_DIR="$(mktemp -d "$TASKS_DIR/jojo.XXXXXX")"
fi

if [[ -d "$CWD/.git" ]] && ! grep -qs '^\.fangyang/$' "$CWD/.gitignore" 2>/dev/null; then
  printf '\n# fangyang (放羊) task files and manifests\n.fangyang/\n' >> "$CWD/.gitignore"
  echo "gitignore: added .fangyang/ to $CWD/.gitignore"
fi

# Rule 4a: resolve the owner name before building the pen label.
# Read the controller's current tab label first: it doubles as the
# "original label" recorded in the manifest for harvest --close-tab restore.
CTRL_TAB_ORIG=""
if [[ -n "${HERDR_TAB_ID:-}" ]]; then
  CTRL_TAB_ORIG="$(herdr tab get "$HERDR_TAB_ID" 2>/dev/null | json_get result tab label 2>/dev/null || true)"
fi
OWNER_SRC="${OWNER_SRC:-explicit}"
if [[ "$DBZ_TIER" == "manager" ]]; then
  OWNER="$DBZ_OWNER"
  OWNER_SRC="界王拳一线主角"
elif [[ "$DBZ_TIER" == "worker" ]]; then
  OWNER="$DBZ_OWNER"
  OWNER_SRC="界王拳二线战士"
fi
if [[ -z "$OWNER" || "$OWNER" == "auto" ]]; then
  OWNER_SRC="explicit"
  WS_LABELS=""
  if [[ -n "$WORKSPACE" ]]; then
    WS_LABELS="$(herdr tab list --workspace "$WORKSPACE" 2>/dev/null | python3 -c 'import json,sys
try:
    obj = json.load(sys.stdin)
    print(" ".join(str(t.get("label", "")) for t in obj["result"]["tabs"]))
except Exception:
    print("")' || true)"
  fi
  OWNER="$(pick_western_owner "$CTRL_TAB_ORIG" "$WS_LABELS")"
  if [[ -n "$CTRL_TAB_ORIG" && "$CTRL_TAB_ORIG" == "$OWNER"* ]]; then
    OWNER_SRC="western, kept from this tab"
  else
    OWNER_SRC="western, random pick"
  fi
fi
LABEL="${LABEL:-${OWNER}的羊圈 · ${WORK}}"
if [[ -n "$DBZ_TIER" && "$LABEL_EXPLICIT" == "0" ]]; then
  # 界王拳 Tab 标签显式写出一线根角色与当前 Manager/父级角色。
  # 显式 --label 优先：所有 Manager 并列的「指挥部」Tab 等自定义布局由调用方命名。
  LABEL="${DBZ_ROOT_DISPLAY}·${DBZ_PARENT_DISPLAY}的界王拳 · ${WORK}"
fi
if (( IN_TAB == 1 )); then
  # 普通放羊保留原有“owner · work”；界王拳 Worker 保留父子链标签。
  if [[ -z "$DBZ_TIER" ]]; then
    LABEL="${OWNER} · ${WORK}"
  fi
fi

# Manager 圈与 Worker 圈可能共用同一个 Tab 标签（Worker fanout 照抄 Manager 层
# work 名时）。manifest 文件名按 tier 分流：worker 圈固定带 -workers 后缀，
# 不再依赖「同名加 tab id」的去重兜底，领导圈与 Worker 圈的清单一眼可辨。
MANIFEST_STEM="${LABEL// /_}"
# Path safety: LABEL derives from free text (e.g. a kaio-ken work name truncated
# from the user request, which can begin with "docs/…"). An embedded separator
# would turn the manifest path into a nonexistent subdirectory and the redirect
# below would die with ENOENT, killing the whole fold — so the stem is forced
# back to a single filename component.
# (Keep the bracket as [\/...]: under bash 3.2 inside double quotes this form
# works, while [\\/...] silently substitutes nothing.)
MANIFEST_STEM="${MANIFEST_STEM//[\/:?%*|<>]/_}"
if [[ "$DBZ_TIER" == "worker" ]]; then
  MANIFEST_STEM="${MANIFEST_STEM}-workers"
fi
MANIFEST="$TASKS_DIR/herdr-${MANIFEST_STEM}-agents.tsv"
FOCUS_FLAG="--no-focus"
if (( FOCUS == 1 )); then FOCUS_FLAG="--focus"; fi

# Mode marker, written as manifest metadata ("#" lines are skipped by harvest).
MODE_META="#mode=tab"
if (( IN_TAB == 1 )); then
  MODE_META="#mode=in-tab"
  # Workers become siblings of the caller's own pane inside the caller's tab.
  # No new tab is created and the caller's tab is NOT renamed: that tab is the
  # manager's own workspace, and harvest --close-tab must only remove the
  # worker panes, never the manager's tab.
  TAB_ID="$HERDR_TAB_ID"
  ANCHOR_PANE="$HERDR_PANE_ID"
elif [[ -n "$NEW_WORKSPACE_LABEL" ]]; then
  TAB_JSON="$(herdr workspace create --cwd "$CWD" --label "$NEW_WORKSPACE_LABEL" "$FOCUS_FLAG")"
  WORKSPACE="$(json_get result workspace workspace_id <<< "$TAB_JSON")"
  TAB_ID="$(json_get result tab tab_id <<< "$TAB_JSON")"
  ANCHOR_PANE="$(json_get result root_pane pane_id <<< "$TAB_JSON")"
  herdr tab rename "$TAB_ID" "$LABEL" >/dev/null
  if (( EXTERNAL == 1 )); then
    echo "external:  created ranch workspace $WORKSPACE ($NEW_WORKSPACE_LABEL); attach with: herdr"
  fi
else
  TAB_JSON="$(herdr tab create --workspace "$WORKSPACE" --cwd "$CWD" --label "$LABEL" "$FOCUS_FLAG")"
  ROOT_PANE="$(printf '%s' "$TAB_JSON" | json_get result root_pane pane_id)"
  TAB_ID="$(printf '%s' "$TAB_JSON" | json_get result tab tab_id)"
  ANCHOR_PANE="$ROOT_PANE"
fi


# Isolation guard: never overwrite another flock's manifest. If the same
# owner+work combination already produced a manifest in this tasks dir, the
# new fold gets a "-<tab_id>" suffix instead of clobbering the old file.
if [[ -e "$MANIFEST" ]]; then
  MANIFEST="$TASKS_DIR/herdr-${MANIFEST_STEM}-${TAB_ID}-agents.tsv"
  echo "note: manifest for '${LABEL}' already exists; this fold writes $MANIFEST"
fi

# Rule 4b: rename the controller's own tab to "<owner> · <work>" so it pairs
# with the pen; the original label is stored in the manifest as
# "#controller_tab_*" metadata so harvest --close-tab can restore it.
# In-tab mode skips this: the caller's tab IS the pen.
# Shared-HQ guard: in kaio-ken three-tier mode ALL Managers share one 指挥部
# tab, and each Manager's Worker-circle fanout runs with that shared tab as its
# caller tab. Renaming it to "<owner> · <work>" would clobber the HQ label for
# everyone (first Manager wins, the 指挥部 marker is lost). A caller tab whose
# label contains 指挥部 is therefore never renamed; Manager task sheets also
# pass --no-controller-rename explicitly, and this guard catches improvised
# invocations that forget the flag.
CTRL_RENAMED=0
CTRL_TAB_META_ID=""
CTRL_TAB_META_LABEL=""
if (( IN_TAB == 0 )) && (( NO_CONTROLLER_RENAME == 0 )) && [[ -n "${HERDR_TAB_ID:-}" ]] && [[ -n "$CTRL_TAB_ORIG" ]]; then
  case "$CTRL_TAB_ORIG" in
    *指挥部*)
      echo "note: caller tab '${CTRL_TAB_ORIG}' is a shared 指挥部 tab; controller rename skipped" >&2
      ;;
    *)
      if herdr tab rename "$HERDR_TAB_ID" "${OWNER} · ${WORK}" >/dev/null 2>&1; then
        CTRL_RENAMED=1
        CTRL_TAB_META_ID="#controller_tab_id=${HERDR_TAB_ID}"
        CTRL_TAB_META_LABEL="#controller_tab_label=${CTRL_TAB_ORIG}"
      else
        echo "warn: fold opened, but could not rename controller tab ${HERDR_TAB_ID}" >&2
      fi
      ;;
  esac
fi

# Grid layout. Tab mode: the new tab's root pane is the first slot. In-tab mode:
# the caller's own pane is the first slot (it stays as the manager's pane), so the
# worker panes grow around it.
if (( IN_TAB == 1 )); then
  SLOTS=$(( COUNT + 1 ))
  COLS=$(( (SLOTS + 1) / 2 ))
  TOP_PANES=("$ANCHOR_PANE")
  for ((i = 1; i < COLS; i++)); do
    NEXT="$(herdr pane split "${TOP_PANES[$((i - 1))]}" --direction right --cwd "$CWD" --no-focus | json_get result pane pane_id)"
    TOP_PANES+=("$NEXT")
  done
  PANES=()
  for ((i = 1; i < ${#TOP_PANES[@]}; i++)); do PANES+=("${TOP_PANES[$i]}"); done
  BOTTOM_NEEDED=$(( SLOTS - COLS ))
  for ((i = 0; i < BOTTOM_NEEDED; i++)); do
    NEXT="$(herdr pane split "${TOP_PANES[$i]}" --direction down --cwd "$CWD" --no-focus | json_get result pane pane_id)"
    PANES+=("$NEXT")
  done
else
  COLS=$(( (COUNT + 1) / 2 ))
  TOP_PANES=("$ANCHOR_PANE")
  for ((i = 1; i < COLS; i++)); do
    NEXT="$(herdr pane split "${TOP_PANES[$((i - 1))]}" --direction right --cwd "$CWD" --no-focus | json_get result pane pane_id)"
    TOP_PANES+=("$NEXT")
  done
  PANES=("${TOP_PANES[@]}")
  BOTTOM_NEEDED=$(( COUNT - COLS ))
  for ((i = 0; i < BOTTOM_NEEDED; i++)); do
    NEXT="$(herdr pane split "${TOP_PANES[$i]}" --direction down --cwd "$CWD" --no-focus | json_get result pane pane_id)"
    PANES+=("$NEXT")
  done
fi

printf 'name\tpane\ttab\tworkspace\n' > "$MANIFEST"
# "#"-prefixed metadata lines are ignored by harvest's TSV parser.
printf '%s\n' "$MODE_META" >> "$MANIFEST"
if [[ -n "$JOJO_MODEL" ]]; then
  jojo_manifest "$MANIFEST" "$JOJO_MODEL" "$COUNT" "$HERDR_PANE_ID" "$KIND"
fi
if [[ -n "$DBZ_TIER" ]]; then
  printf '#dbz_tier=%s\n#dbz_owner=%s\n' "$DBZ_TIER" "$DBZ_OWNER" >> "$MANIFEST"
  printf '#dbz_root=%s\n#dbz_root_display=%s\n' "$DBZ_ROOT_SLUG" "$DBZ_ROOT_DISPLAY" >> "$MANIFEST"
  printf '#dbz_parent=%s\n#dbz_parent_display=%s\n' "$DBZ_PARENT_SLUG" "$DBZ_PARENT_DISPLAY" >> "$MANIFEST"
  printf '#dbz_owner_slug=%s\n#dbz_tab_label=%s\n' "$DBZ_OWNER_SLUG" "$LABEL" >> "$MANIFEST"
  # 每次 fanout 重写映射表，避免上一次的残留条目混进本次角色名单。
  : > "$MANIFEST.dbz-names"
fi
if [[ -n "$CTRL_TAB_META_ID" ]]; then

  printf '%s\n%s\n' "$CTRL_TAB_META_ID" "$CTRL_TAB_META_LABEL" >> "$MANIFEST"
fi


KIND_SRC="explicit"
if (( KIND_AUTO )); then KIND_SRC="same as controller"; fi
if (( KIND_AUTO && EXTERNAL )); then KIND_SRC="external fallback (env sniff, default claude)"; fi
echo "owner:     $OWNER ($OWNER_SRC)"
echo "workspace: $WORKSPACE"
echo "kind:      $KIND ($KIND_SRC)"
echo "tab:       $LABEL ($TAB_ID)"
if (( CTRL_RENAMED )); then
  echo "ctrl tab:  ${OWNER} · ${WORK} (renamed from '${CTRL_TAB_ORIG}'; restored by --close-tab)"
fi

echo "manifest:  $MANIFEST"
if [[ -z "$JOJO_MODEL" ]]; then
  echo "tasks:     write per-agent task files to $TASKS_DIR/<name>-task.md (repo-relative; avoids /tmp permission prompts)"
fi
echo "agents:"

# Isolation: sheep names carry the owner prefix so flocks sharing one
# workspace (or one repo's .fangyang) never mix; exact-name collisions
# (a second fold with the same owner and task names) get -2/-3 suffixes.
# The prefix is the owner's ASCII slug — herdr rejects non-ASCII agent names.
OWNER_PREFIX="$(owner_agent_prefix "$OWNER")"
if [[ -n "$DBZ_TIER" ]]; then
  # 界王拳链路：agent 前缀就是上线的角色 slug（Manager=二线、Worker=三线），
  # 不再叠加西部牛仔的 owner 前缀，避免出现 ascii 前缀 + 中文角色的混搭。
  OWNER_PREFIX="$(dbz_agent_slug "$OWNER")"
fi
ALL_AGENT_NAMES="$(herdr agent list 2>/dev/null | python3 -c 'import json,sys

try:
    obj = json.load(sys.stdin)
    print("\n".join(str(a.get("name") or "") for a in obj["result"]["agents"]))
except Exception:
    pass' || true)"
agent_name_taken() {
  printf '%s\n' "$ALL_AGENT_NAMES" | grep -qxF -- "$1"
}

for ((i = 0; i < COUNT; i++)); do
  if [[ -n "$DBZ_TIER" ]]; then
    CHILD_SLUG="${TASK_NAMES[$i]:-}"
    if [[ -z "$CHILD_SLUG" ]] || ! [[ "$CHILD_SLUG" =~ ^[a-z][a-z0-9_-]{0,31}$ ]]; then
      echo "Error: --dbz-tier requires explicit ASCII character slugs via --tasks" >&2
      exit 2
    fi
    if [[ "$DBZ_TIER" == "worker" ]]; then
      # 三线运行名带直属 Manager 前缀：krillin-chichi；展示名仍只显示子角色。
      BASE="${DBZ_PARENT_SLUG}-${CHILD_SLUG}"
      DISPLAY_NAME="$(dbz_agent_display_name "$(dbz_base_slug "$CHILD_SLUG")")"
    else
      BASE="$CHILD_SLUG"
      DISPLAY_NAME="$(dbz_agent_display_name "$(dbz_base_slug "$CHILD_SLUG")")"
    fi
  elif (( ${#TASK_NAMES[@]} > 0 )); then
    # names in one flock stay distinct instead of both becoming "<owner>-task".
    BASE="${OWNER_PREFIX}-$(slug_or "${TASK_NAMES[$i]}" "task$((i + 1))")"
  else
    BASE="${OWNER_PREFIX}-$(slug_or "$PREFIX" worker)-$((i + 1))"
  fi
  BASE="$(ascii_slug "$BASE")"
  NAME="$BASE"

  SUFFIX=2
  while agent_name_taken "$NAME"; do
    NAME="${BASE}-${SUFFIX}"
    SUFFIX=$((SUFFIX + 1))
  done
  # Reserve immediately so duplicate task names inside one flock also split.
  ALL_AGENT_NAMES="${ALL_AGENT_NAMES}
${NAME}"
  if (( i == 0 )); then FIRST_NAME="$NAME"; fi
  PANE="${PANES[$i]}"
  START_ARGS=(agent start "$NAME" --kind "$KIND" --pane "$PANE" --timeout 120000)
  if [[ -n "$JOJO_MODEL" ]]; then START_ARGS+=(-- --model "$JOJO_MODEL"); fi
  if herdr "${START_ARGS[@]}" >/dev/null; then
    printf '  %-20s %s\n' "$NAME" "$PANE"
    printf '%s\t%s\t%s\t%s\n' "$NAME" "$PANE" "$TAB_ID" "$WORKSPACE" >> "$MANIFEST"
    # 名字映射只在 agent 真正启动成功后写入：否则启动失败的记录会让
    # 派发、监控和收割去找一个不存在的 agent。
    if [[ -n "$DBZ_TIER" ]]; then
      printf '%s\t%s\n' "$NAME" "$DISPLAY_NAME" >> "$MANIFEST.dbz-names"
    fi
  else
    printf '  %-20s %s  (start failed)\n' "$NAME" "$PANE" >&2
    if [[ -n "$JOJO_MODEL" ]]; then exit 1; fi
  fi
done

if [[ -n "$JOJO_MODEL" ]]; then
  jojo_tasks "$MANIFEST"
  exit
fi

# FIRST_NAME was captured from the first sheep above (owner-prefixed,
# collision-suffixed) so the printed commands point at THIS fold's agents.

# Path referenced in the first-sheep prompt: repo-relative when the tasks dir
# lives under --cwd (cleaner prompt), absolute otherwise (still unambiguous).
FIRST_TASK_FILE="$TASKS_DIR/${FIRST_NAME}-task.md"
case "$FIRST_TASK_FILE" in
  "$CWD"/*) FIRST_TASK_FILE="${FIRST_TASK_FILE#"$CWD"/}" ;;
esac

cat <<EOF

Harvest with (flock stays open for review):
  "$SCRIPT_DIR/harvest.sh" --manifest "$MANIFEST" --wait 1800000

After the user has reviewed and confirmed, close the whole fold:
  "$SCRIPT_DIR/harvest.sh" --manifest "$MANIFEST" --close-tab

Next:
  herdr agent prompt ${FIRST_NAME} "Read ${FIRST_TASK_FILE} and execute it exactly. Stay in scope. Do not commit."
  herdr agent wait ${FIRST_NAME} --until idle --until done --until blocked --timeout 1800000
  herdr agent read ${FIRST_NAME} --lines 160

If an agent still hits an external-directory permission prompt (only when task
files were placed outside the repo, e.g. /tmp):
  herdr agent send-keys ${FIRST_NAME} right enter
  herdr agent send-keys ${FIRST_NAME} enter
EOF
