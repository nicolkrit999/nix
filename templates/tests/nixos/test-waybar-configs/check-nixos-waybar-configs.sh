#!/usr/bin/env bash
# Usage:
#   bash check-nixos-waybar-configs.sh

set -uo pipefail
# Full stderr of every failing nix call goes into the test log (CI artifact + local
# ~/.local/state/nix-tests/); a no-op unless run via run-test.py. See the file.
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
export FLAKE_ROOT="${FLAKE_ROOT:-$REPO_ROOT}"
SCENARIO="$DIR/01-scenario-waybar-configs.nix"

if [[ -z ${WBC_INNER:-} ]]; then
  WBC_INNER=1 exec nix shell --inputs-from "$REPO_ROOT" nixpkgs#jq nixpkgs#bash nixpkgs#coreutils nixpkgs#gnused nixpkgs#gnugrep nixpkgs#python3 -c bash "$0" "$@"
fi

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BOLD='\033[1m'; DIM='\033[2m'; NC='\033[0m'

PASS=0
FAIL=0
declare -a FAILURES=()

pass() { printf "${GREEN}✓ PASS${NC}\n"; PASS=$((PASS + 1)); }
fail() { printf "${RED}✗ FAIL${NC}\n"; FAIL=$((FAIL + 1)); FAILURES+=("$1|$2"); }

report() {
  local label=$1 value=$2
  printf "  %-78s " "$label"
  if [[ $value == ok ]]; then pass; else fail "$label" "$value"; fi
}

evaljson() {
  nix eval --json --impure --file "$SCENARIO" "$1" >"$2" 2>"$WORK/err" ||
    { report "evaluate $1" "EVAL ERROR: $(grep -E 'error:' "$WORK/err" | head -3 | tr '\n' ' ')"; return 1; }
}

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo ""
echo -e "${BOLD}=== Waybar configs (hyprland / mango / niri / driftwm on fixture hosts + mango without monitors) ===${NC}"

echo ""
echo -e "${BOLD}structure and wiring${NC}"
if evaljson results "$WORK/results.json"; then
  while IFS=$'\t' read -r variant check value; do
    report "[$variant] $check" "$value"
  done < <(jq -r 'to_entries[] | .key as $v | .value | to_entries[] | [$v, .key, .value] | @tsv' "$WORK/results.json")
fi

echo ""
echo -e "${BOLD}scenario controls${NC}"
if evaljson control "$WORK/control.json"; then
  while IFS=$'\t' read -r check value; do
    report "control: $check" "$value"
  done < <(jq -r 'to_entries[] | [.key, .value] | @tsv' "$WORK/control.json")
fi

echo ""
echo -e "${BOLD}packages of each waybar enabled alone${NC}"
if evaljson packages "$WORK/packages.json"; then
  while IFS=$'\t' read -r check value; do
    report "$check" "$value"
  done < <(jq -r 'to_entries[] | [.key, .value] | @tsv' "$WORK/packages.json")
fi

echo ""
echo -e "${BOLD}generated config JSON${NC}"
if evaljson json-texts "$WORK/json.json"; then
  n=0
  for k in $(jq -r 'keys[]' "$WORK/json.json"); do
    n=$((n + 1))
    if out=$(jq -e 'select(type == "object" or type == "array")' <<<"$(jq -r --arg k "$k" '.[$k]' "$WORK/json.json")" 2>&1 >/dev/null); then report "[$k] jq parses config" ok; else report "[$k] jq parses config" "${out:-not an object/array}"; fi
  done
  [[ $n -ge 10 ]] && report "config JSON corpus has at least 10 files" ok || report "config JSON corpus has at least 10 files" "only $n"
fi
if echo '{"a": ' | jq -e . >/dev/null 2>&1; then report "control: jq rejects truncated JSON" "jq accepted invalid JSON"; else report "control: jq rejects truncated JSON" ok; fi

echo ""
echo -e "${BOLD}exec / on-click shell syntax (bash -n)${NC}"
if evaljson snippets "$WORK/snippets.json"; then
  mkdir -p "$WORK/sh"
  total=0; bad=0
  while IFS= read -r k; do
    f="$WORK/sh/$(printf '%s' "$k" | tr '/ ' '__').sh"
    jq -r --arg k "$k" '.[$k]' "$WORK/snippets.json" >"$f"
    total=$((total + 1))
    if ! out=$(bash -n "$f" 2>&1); then
      bad=$((bad + 1)); report "$k" "$out"
    fi
  done < <(jq -r 'keys[]' "$WORK/snippets.json")
  report "all $total snippets pass bash -n" "$([[ $bad -eq 0 && $total -ge 50 ]] && echo ok || echo "$bad bad of $total (need >= 50 snippets)")"
fi

echo ""
echo -e "${BOLD}custom/coffee exec output (systemctl stubbed: coffee.service active / inactive)${NC}"
if [[ -s $WORK/snippets.json ]]; then
  mkdir -p "$WORK/cbin"
  printf '#!/usr/bin/env bash\n[[ "$*" == "--user is-active --quiet coffee.service" ]] || exit 64\nexit "$WB_COFFEE_RC"\n' >"$WORK/cbin/systemctl"
  chmod +x "$WORK/cbin/systemctl"
  coffee_out() {
    local snippet=$1 rc=$2
    sed -E "s#/nix/store/[^ ]+/bin/systemctl#$WORK/cbin/systemctl#" <<<"$snippet" >"$WORK/coffee.sh"
    grep -q "$WORK/cbin/systemctl" "$WORK/coffee.sh" || { echo "systemctl path not found in exec"; return; }
    WB_COFFEE_RC=$rc bash "$WORK/coffee.sh" 2>&1
  }
  coffee_state() {
    local out=$1 class=$2 icon=$3
    jq -e --arg c "$class" --arg i "$icon" '.class == $c and (.text | test("^<span color=.#[0-9a-f]{6}.>" + $i + "</span>$")) and (.tooltip | length > 0)' <<<"$out" >/dev/null 2>&1 &&
      echo ok || echo "got: $out"
  }
  n=0
  while IFS= read -r k; do
    n=$((n + 1))
    snip=$(jq -r --arg k "$k" '.[$k]' "$WORK/snippets.json")
    report "[$k] coffee on: class active, cup glyph, tooltip" "$(coffee_state "$(coffee_out "$snip" 0)" active $'\xf3\xb0\x85\xb6')"
    report "[$k] coffee off: shown (class off, struck cup glyph, tooltip)" "$(coffee_state "$(coffee_out "$snip" 3)" off $'\xf3\xb0\xbe\xaa')"
  done < <(jq -r 'keys[] | select(endswith("/custom/coffee.exec"))' "$WORK/snippets.json")
  report "coffee exec corpus has at least 3 snippets" "$([[ $n -ge 3 ]] && echo ok || echo "only $n")"
  report "control: the off-state check rejects the old hidden-when-off output" "$([[ $(coffee_state '{"text":"","class":"off"}' off $'\xf3\xb0\xbe\xaa') != ok ]] && echo ok || echo "accepted an empty off pill")"
fi

echo ""
echo -e "${BOLD}panel keyboard and mic commands (compositor and wpctl stubbed)${NC}"
if [[ -s $WORK/snippets.json ]]; then
  mkdir -p "$WORK/pbin"
  cat >"$WORK/pbin/hyprctl" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == "devices -j" ]] || exit 64
echo '{"keyboards":[{"name":"other","main":true,"active_keymap":"Italian"},{"name":"test-keyboard","main":false,"active_keymap":"English (US)"}]}'
STUB
  cat >"$WORK/pbin/niri" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == "msg -j keyboard-layouts" ]] || exit 64
echo '{"names":["English (US)","German"],"current_idx":1}'
STUB
  cat >"$WORK/pbin/mmsg" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == "get keyboardlayout" ]] || exit 64
echo '{"layout":"French"}'
STUB
  cat >"$WORK/pbin/wpctl" <<'STUB'
#!/usr/bin/env bash
case $1 in
inspect) exit "$WB_NOSOURCE" ;;
get-volume) echo "Volume: 0.50$WB_MUTED" ;;
*) echo "$*" >>"$WB_CALLS" ;;
esac
STUB
  cat >"$WORK/pbin/driftwm" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == "msg --json layout" ]] || exit 64
echo '{"Ok":{"Layout":"Spanish"}}'
STUB
  chmod +x "$WORK"/pbin/*
  run_panel() {
    local cmd
    cmd=$(jq -r --arg k "$1" '.[$k] // empty' "$WORK/snippets.json" | sed -E 's#/nix/store/[^ ]+/bin/jq#jq#g')
    [[ -n $cmd ]] || { echo "no command $1"; return; }
    PATH="$WORK/pbin:$PATH" WB_NOSOURCE=${2:-0} WB_MUTED=${3:-} WB_CALLS="$WORK/wpctl.calls" bash -c "$cmd" 2>&1
  }
  expect() {
    local label=$1 want=$2 got=$3
    report "$label" "$([[ $got == "$want" ]] && echo ok || echo "want '$want', got '$got'")"
  }
  expect "hyprland keyboardState reads the named keyboard" "English (US)" "$(run_panel fixture-full/hyprland/panel.keyboardState)"
  expect "hyprland keyboardState without keyboardName reads the main keyboard" "Italian" "$(run_panel fixture-bare/hyprland/panel.keyboardState)"
  expect "niri keyboardState reads the current layout" "German" "$(run_panel fixture-full/niri/panel.keyboardState)"
  expect "mango keyboardState reads the current layout" "French" "$(run_panel fixture-full/mango/panel.keyboardState)"
  expect "driftwm keyboardState reads the current layout" "Spanish" "$(run_panel fixture-full/driftwm/panel.keyboardState)"
  for wm in hyprland mango niri driftwm; do
    : >"$WORK/wpctl.calls"
    run_panel "fixture-full/$wm/panel.micToggle" >/dev/null
    expect "[$wm] micToggle toggles the default source" "set-mute @DEFAULT_AUDIO_SOURCE@ toggle" "$(cat "$WORK/wpctl.calls")"
  done
fi

echo ""
echo -e "${BOLD}calendar popup package (derivation only, nothing built)${NC}"
if evaljson calendarDrvs "$WORK/caldrv.json"; then
  for wm in hyprland mango niri driftwm; do
    fixup=$(nix derivation show "$(jq -r --arg w "$wm" '.[$w]' "$WORK/caldrv.json")" 2>"$WORK/err" | jq -r '.. | .preFixup? // empty')
    report "[$wm] waybar-calendar is wrapped with control-center.py as its surface module and the layer shell" \
      "$([[ $fixup =~ --set\ CALENDAR_SURFACE\ /nix/store/[^\ ]*control-center\.py && $fixup == *"--set CC_LAYER_SHELL /nix/store/"* ]] && echo ok || echo "preFixup: ${fixup:-$(tail -2 "$WORK/err")}")"
  done
fi

echo ""
echo -e "${BOLD}driftwm window title (driftwm stubbed, the generated jq filter)${NC}"
if evaljson title "$WORK/title.json"; then
  if filter=$(nix build --no-link --print-out-paths "$(jq -r .filterDrv "$WORK/title.json")^out" 2>"$WORK/err"); then
    mkdir -p "$WORK/tbin"
    cat >"$WORK/tbin/driftwm" <<'STUB'
#!/usr/bin/env bash
case "$*" in
"msg --json state") cat "$TW/state.json" ;;
"msg --json focus") cat "$TW/focus.json" ;;
*) exit 64 ;;
esac
STUB
    chmod +x "$WORK/tbin/driftwm"
    jq -r .exec "$WORK/title.json" |
      sed -E "s#/nix/store/[^ ]+/bin/jq#jq#g; s#/nix/store/[^ ]+-driftwm-window-title\.jq#$filter#" >"$WORK/title.sh"
    userhost=$(jq -r '.userHost | split("\"")[0]' "$WORK/title.json")
    win() { jq -cn --argjson id "$1" --arg t "$2" --argjson f "$3" --argjson x "$4" --argjson y "${5:-0}" '{id:$id,app_id:"a",title:$t,position:[$x,$y],size:[400,300],is_focused:$f,is_widget:false}'; }
    title_of() {
      local output=$1 windows=$2 pinned=${3:-[]} focus=${4:-null}
      jq -cn --argjson w "$windows" --argjson p "$pinned" '{Ok:{State:{windows:$w,pinned:$p,outputs:[
        {name:"DP-1",camera:[0,0],zoom:1,size:[2560,1440],active:true},
        {name:"DP-2",camera:[-5000,0],zoom:0.25,size:[1440,2560],active:false}]}}}' >"$WORK/state.json"
      jq -cn --argjson f "$focus" '{Ok:{Focused:(if $f == null then null else {id:$f,app_id:"a"} end)}}' >"$WORK/focus.json"
      TW=$WORK PATH="$WORK/tbin:$PATH" WAYBAR_OUTPUT_NAME=$output bash "$WORK/title.sh" 2>&1
    }
    texpect() { report "title: $1" "$([[ $3 == "$2" ]] && echo ok || echo "want '$2', got '$3'")"; }
    near=$(win 1 'Near & <b>' true 100)
    texpect "focused window in this monitor's view, markup escaped" 'Near &amp; &lt;b&gt;' "$(title_of DP-1 "[$near]")"
    texpect "cut to 25 characters" 'abcdefghijklmnopqrstuvwxy' "$(title_of DP-1 "[$(win 1 abcdefghijklmnopqrstuvwxyz0123 true 0)]")"
    texpect "unfocused window gives the fallback" "$userhost" "$(title_of DP-1 "[$(win 1 Near false 0)]")"
    texpect "focused window just inside the right edge" Edge "$(title_of DP-1 "[$(win 1 Edge true 1479)]")"
    texpect "focused window just past the right edge gives the fallback" "$userhost" "$(title_of DP-1 "[$(win 1 Edge true 1481)]")"
    texpect "focused window above the view gives the fallback" "$userhost" "$(title_of DP-1 "[$(win 1 High true 0 871)]")"
    texpect "the other monitor does not show a window outside its view" "$userhost" "$(title_of DP-2 "[$near]")"
    texpect "a zoomed out monitor sees a far window" Far "$(title_of DP-2 "[$(win 1 Far true -2200)]")"
    texpect "without an output name the active monitor is used" Near "$(title_of '' "[$(win 1 Near true 0)]")"
    pin='[{"id":7,"output":"DP-1","title":"Pinned"}]'
    texpect "focused pinned window on this monitor" Pinned "$(title_of DP-1 '[]' "$pin" 7)"
    texpect "pinned window of another monitor gives the fallback" "$userhost" "$(title_of DP-2 '[]' "$pin" 7)"
    texpect "pinned window without focus gives the fallback" "$userhost" "$(title_of DP-1 '[]' "$pin" null)"
    printf 'exit 1\n' >"$WORK/tbin/driftwm"
    texpect "driftwm not answering gives the fallback" "$userhost" "$(PATH="$WORK/tbin:$PATH" WAYBAR_OUTPUT_NAME=DP-1 bash "$WORK/title.sh" 2>&1)"
    report "title: control: the fallback is not empty and names the fixture host" "$([[ -n $userhost && $userhost == *krit* ]] && echo ok || echo "fallback '$userhost'")"
  else
    report "realise the title filter" "$(tail -3 "$WORK/err" | tr '\n' ' ')"
  fi
fi

echo ""
echo -e "${BOLD}clock, notification, wifi and bluetooth toggle behaviour (nmcli, swaync-client, bluetoothctl, rfkill stubbed)${NC}"
if [[ -s $WORK/snippets.json && -s $WORK/json.json ]]; then
  n=0
  while IFS=$'\t' read -r check value; do
    n=$((n + 1))
    report "$check" "$value"
  done < <(python3 -I -B "$DIR/bar_exec_checks.py" "$WORK/snippets.json" "$WORK/json.json" 2>"$WORK/err")
  report "bar behaviour checks ran to the end (at least 30)" "$([[ $n -ge 30 && ! -s $WORK/err ]] && echo ok || echo "$n results, stderr: $(tail -3 "$WORK/err" | tr '\n' ' ')")"
fi

printf 'if [ -n "$x" ]; then\n  echo hi\n' >"$WORK/bad.sh"
if bash -n "$WORK/bad.sh" 2>/dev/null; then report "control: bash -n rejects unterminated if" "bash accepted invalid script"; else report "control: bash -n rejects unterminated if" ok; fi

echo ""
echo -e "${DIM}──────────────────────────────────────────────────────────────────────${NC}"
if [[ $FAIL -eq 0 ]]; then
  echo -e "${GREEN}${BOLD}All $PASS checks passed.${NC}"
  exit 0
fi
echo -e "${RED}${BOLD}FAILURES ($FAIL of $((PASS + FAIL))):${NC}"
for entry in "${FAILURES[@]}"; do
  IFS="|" read -r label detail <<<"$entry"
  echo -e "  ${RED}✗${NC} ${BOLD}$label${NC}"
  echo -e "    ${YELLOW}→ $detail${NC}"
done
exit 1
