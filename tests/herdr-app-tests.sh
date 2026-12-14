#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/fangyang-app-test.XXXXXX")"
TEST_DIR="$(cd "$TEST_DIR" && pwd -P)"
trap 'rm -rf "$TEST_DIR"' EXIT
export TEST_DIR HOME="$TEST_DIR/home"
export PATH="$TEST_DIR/bin:$PATH"
unset HERDR_ENV HERDR_WORKSPACE_ID HERDR_BIN_PATH FANGYANG_HERDR_BIN FANGYANG_HERDR_BACKEND HC_TERMINAL_ID
mkdir -p "$TEST_DIR/bin" "$TEST_DIR/repo with spaces" "$HOME"

cat > "$TEST_DIR/bin/herdr" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_DIR/tui.log"
printf 'TUI skill\n'
STUB

cat > "$TEST_DIR/bin/hc" <<'STUB'
#!/usr/bin/env bash
set -eu
printf '%s\n' "$*" >> "$TEST_DIR/core.log"
case "$1" in
  --skill) echo 'Core skill' ;;
  get)
    tab=tbFold
    status=idle
    case "$3" in
      t1) tab=tbOwn ;;
      t3) [[ ! -e "$TEST_DIR/working" ]] || status=working ;;
    esac
    [[ ! -e "$TEST_DIR/wrong-core" ]] || tab=tbOther
    [[ ! -e "$TEST_DIR/caller-shell" || "$3" != t1 ]] || status=""
    jq -cn --arg address "$3" --arg tab "$tab" --arg status "$status" \
      '{address:$address, state:"live", status:(if $status == "" then null else {app:"codex",state:$status} end), labels:{"herdr.space":"spOwn","herdr.tab":$tab}}' ;;
  read) echo "output from $4" ;;
  send) [[ "$2" != t3 || ! -e "$TEST_DIR/send-fails" ]] ;;
  wait) echo ready ;;
  *) exit 99 ;;
esac
STUB

cat > "$TEST_DIR/bin/herdr-app" <<'STUB'
#!/usr/bin/env bash
set -eu
jq -cn --args '$ARGS.positional' -- "$@" >> "$TEST_DIR/app.log"
case "$1 ${2:-}" in
  '--skill ') echo 'App skill' ;;
  'ls ')
    [[ ! -e "$TEST_DIR/offline" ]] || exit 1
    jq -cn --argjson count "$(cat "$TEST_DIR/count" 2>/dev/null || echo 1)" '[range(2; $count + 1) | {terminal:"t\(.)",pane:"p\(.)"}] as $workers
      | {spaces:[{id:"spFocused",active:true,machine:null,tabs:[{id:"tbFocused",terminals:[{terminal:"t99",pane:"p99"}]}]},
        {id:"spOwn",active:false,machine:null,tabs:[{id:"tbOwn",terminals:[{terminal:"t1",pane:"p1"}]},
          {id:"tbFold",terminals:$workers}]}]}' ;;
  'do tab.new'|'do pane.split')
    if [[ "$2" == tab.new ]]; then
      count=2
    else
      count=$(( $(cat "$TEST_DIR/count") + 1 ))
    fi
    printf '%s\n' "$count" > "$TEST_DIR/count"
    jq -cn --arg pane "p$count" --arg terminal "t$count" '{pane:$pane,terminal:$terminal}' ;;
  'do pane.close') echo '{}' ;;
  *) exit 99 ;;
esac
STUB

cat > "$TEST_DIR/bin/codex" <<'STUB'
#!/usr/bin/env bash
exit 99
STUB
chmod +x "$TEST_DIR/bin/"*

control() { bash "$REPO_DIR/scripts/herdr-control.sh" "$@"; }
fanout() { bash "$REPO_DIR/scripts/fanout.sh" --cwd "$TEST_DIR/repo with spaces" "$@"; }
harvest() { bash "$REPO_DIR/scripts/harvest.sh" "$@"; }
reject() {
  if "$@"; then
    printf 'Expected failure: %s\n' "$*" >&2
    return 1
  fi
}

[[ "$(control backend)" == external ]]
export HERDR_ENV=1 HERDR_WORKSPACE_ID=wLegacy
[[ "$(control backend)" == tui && "$(control --skill)" == 'TUI skill' ]]
export HC_TERMINAL_ID=t1
[[ "$(control backend)" == app && "$(control --skill)" == $'App skill\n\nCore skill' ]]
[[ "$(FANGYANG_HERDR_BACKEND=tui control backend)" == tui ]]
: > "$TEST_DIR/tui.log"

fanout --count 3 --tasks api,ui,tests --work 'fix app' > "$TEST_DIR/out"
manifest="$(LC_ALL=C sed -n 's/^manifest:  //p' "$TEST_DIR/out")"
[[ -f "$manifest" && "$manifest" == "$TEST_DIR/repo with spaces/.fangyang/app."*/agents.tsv ]]
grep -qx '#backend=app' "$manifest"
grep -qx $'api\tp2\ttbFold\tspOwn\tt2' "$manifest"
grep -qx $'ui\tp3\ttbFold\tspOwn\tt3' "$manifest"
grep -qx $'tests\tp4\ttbFold\tspOwn\tt4' "$manifest"
jq -es --arg cwd "$TEST_DIR/repo with spaces" '
  map(select(.[0] == "do")) | length == 3 and
  (.[0][2:10] == ["--space","spOwn","--name","主控的羊圈 · fix app","--folder",$cwd,"--argv",.[0][9]]) and
  (.[0][-2:] == ["--focus","false"]) and
  (.[0][9] | fromjson | .[4] == $cwd and (.[5] | endswith("/codex"))) and
  (.[0][9] | fromjson | .[-1] == "--no-daemon") and
  (.[1][2:6] == ["--pane","p2","--direction","right"]) and (.[2][2:6] == ["--pane","p2","--direction","down"])' "$TEST_DIR/app.log" >/dev/null

harvest --manifest "$manifest" --wait 1200 > "$TEST_DIR/harvest"
grep -qx 'wait --timeout 2 t2' "$TEST_DIR/core.log"
grep -qx 'output from t3' "$TEST_DIR/harvest"
! grep -q 'pane.close' "$TEST_DIR/app.log"
touch "$TEST_DIR/working"
reject harvest --manifest "$manifest" --close-tab > /dev/null
! grep -q 'pane.close' "$TEST_DIR/app.log"
rm "$TEST_DIR/working"
harvest --manifest "$manifest" --close-tab > /dev/null
[[ $(grep -c 'pane.close' "$TEST_DIR/app.log") -eq 3 ]]
! grep -q 'tab.close' "$TEST_DIR/app.log"

jojo() { bash "$REPO_DIR/scripts/jojo.sh" "$@"; }
pick() { python3 "$REPO_DIR/tests/jojo-tty.py" "$1" --cwd "$TEST_DIR/repo with spaces" --jojo --count 2 --tasks api,ui; }
reject jojo dispatch "$manifest"
: > "$TEST_DIR/app.log"
: > "$TEST_DIR/core.log"
export FANGYANG_JOJO_MODELS='first, mini'
reject fanout --jojo --count 2 </dev/null 2> "$TEST_DIR/no-choice"
grep -q -- '--jojo MODEL' "$TEST_DIR/no-choice"
reject pick ''
reject pick '3'
reject pick 'bad model'
reject fanout --jojo '--help'
reject fanout --jojo 'small --extra'
reject fanout --jojo mini --kind unsupported
jq -es 'all(.[]; .[0] != "do")' "$TEST_DIR/app.log" >/dev/null
pick 2 > "$TEST_DIR/jojo" 2> "$TEST_DIR/choices"
grep -qF '2) mini' "$TEST_DIR/choices"
unset FANGYANG_JOJO_MODELS
stands="$(LC_ALL=C sed -n 's/^manifest:  //p' "$TEST_DIR/jojo")"
dir="${stands%/*}"
jq -es 'map(select(.[0] == "do")) | length == 2 and
  all(.[]; (.[index("--argv") + 1] | fromjson | .[-3:]) == ["--no-daemon","--model","mini"])' \
  "$TEST_DIR/app.log" >/dev/null
grep -qx '#jojo_model=mini' "$stands"
grep -qx '#jojo_kind=codex' "$stands"
grep -q TODO_JOJO "$dir/api-task.md"
echo 'Implement API and run tests' > "$dir/api-task.md"
reject jojo dispatch "$stands"
echo 'Implement UI and run tests' > "$dir/ui-task.md"
HC_TERMINAL_ID=t3 reject jojo dispatch "$stands"
touch "$TEST_DIR/working"
reject jojo dispatch "$stands"
rm "$TEST_DIR/working"
touch "$TEST_DIR/wrong-core"
reject jojo dispatch "$stands"
rm "$TEST_DIR/wrong-core"
[[ $(grep -c '^send ' "$TEST_DIR/core.log") == 0 ]]

# A partial send can resume without sending the first assignment twice.
touch "$TEST_DIR/send-fails"
reject jojo dispatch "$stands"
rm "$TEST_DIR/send-fails"
jojo dispatch "$stands"
[[ $(grep -c '^send t2 ' "$TEST_DIR/core.log") == 1 ]]
[[ $(grep -c '^send t3 ' "$TEST_DIR/core.log") == 2 ]]
grep -qF "api-r0.report.md" "$TEST_DIR/core.log"
printf 'API evidence\nTests passed\n\nfull API log\n' > "$dir/api-r0.report.md"
printf 'UI evidence\r\n\r\nfull UI log\r\n' > "$dir/ui-r0.report.md"
reject jojo status "$stands" > "$TEST_DIR/brief"
grep -qF 'API evidence' "$TEST_DIR/brief"
grep -qF 'Tests passed' "$TEST_DIR/brief"
grep -qF 'UI evidence' "$TEST_DIR/brief"
reject grep -q 'full .* log' "$TEST_DIR/brief"
jojo accept "$stands" api 'verified API tests'
reject jojo retry "$stands" api 'already accepted'
jojo retry "$stands" ui 'check empty result'
grep -qx 'check empty result' "$dir/ui-r1.request.md"
reject jojo accept "$stands" ui 'old report must not count'
reject jojo status "$stands" > "$TEST_DIR/brief"
reject grep -q 'evidence' "$TEST_DIR/brief"
grep -qF 'awaiting report (round 1)' "$TEST_DIR/brief"
echo 'UI revised' > "$dir/ui-r1.report.md"
jojo accept "$stands" ui 'verified rendering'
jojo status "$stands" > "$TEST_DIR/accepted"
grep -qx 'Accepted: 2/2' "$TEST_DIR/accepted"
[[ $(grep -c '^send t2 ' "$TEST_DIR/core.log") == 1 ]]
[[ $(grep -c '^send t3 ' "$TEST_DIR/core.log") == 3 ]]
harvest --manifest "$stands" --wait 500 > "$TEST_DIR/harvest"
grep -qx 'ui: idle (t3)' "$TEST_DIR/harvest"
grep -qx 'wait --timeout 1 t3' "$TEST_DIR/core.log"
reject grep -q '^read ' "$TEST_DIR/core.log"
harvest --manifest "$stands" --lines 8 > "$TEST_DIR/harvest"
grep -qx 'read --lines 8 t3' "$TEST_DIR/core.log"
grep -qx 'output from t3' "$TEST_DIR/harvest"
[[ $(grep -c 'pane.close' "$TEST_DIR/app.log") == 0 ]]
fanout --jojo mini --count 8 > "$TEST_DIR/roster"
roster="$(LC_ALL=C sed -n 's/^manifest:  //p' "$TEST_DIR/roster")"
[[ -f "${roster%/*}/star-platinum-task.md" && -f "${roster%/*}/heavens-door-task.md" ]]

printf 'name\tpane\ttab\tworkspace\n' > "$TEST_DIR/legacy.tsv"
reject harvest --manifest "$TEST_DIR/legacy.tsv"
reject bash "$REPO_DIR/scripts/ensure-herdr.sh"
reject bash "$REPO_DIR/scripts/kaio-ken-orchestrate.sh" --request 'test' --cwd "$TEST_DIR/repo with spaces"
reject fanout --workspace spFocused
reject fanout --count 2 --tasks api,api
HC_TERMINAL_ID=t999 reject fanout --count 2
: > "$TEST_DIR/app.log"
touch "$TEST_DIR/caller-shell"
reject fanout --count 2 --kind codex 2> "$TEST_DIR/caller-shell-out"
grep -qF 'no agent in the caller pane' "$TEST_DIR/caller-shell-out"
jq -es 'all(.[]; .[0] != "do")' "$TEST_DIR/app.log" >/dev/null
rm "$TEST_DIR/caller-shell"
touch "$TEST_DIR/wrong-core"
reject fanout --count 2
rm "$TEST_DIR/wrong-core"
touch "$TEST_DIR/offline"
reject fanout --count 2
[[ ! -s "$TEST_DIR/tui.log" ]]
printf 'ALL HERDR APP TESTS PASSED\n'
