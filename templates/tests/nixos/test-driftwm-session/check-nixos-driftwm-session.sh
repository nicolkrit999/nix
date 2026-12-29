#!/usr/bin/env bash
# Usage:
#   bash check-nixos-driftwm-session.sh

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
export FLAKE_ROOT="${FLAKE_ROOT:-$REPO_ROOT}"
SCENARIO="$DIR/01-scenario-driftwm-session.nix"
SCRIPT="${DRIFTWM_STARTUP_SCRIPT:-$REPO_ROOT/modules/nixos/programs/de-wm/driftwm/driftwm-startup.sh}"

if [[ -z ${DWS_INNER:-} ]]; then
  DWS_INNER=1 exec nix shell --inputs-from "$REPO_ROOT" nixpkgs#jq nixpkgs#coreutils nixpkgs#gnugrep -c bash "$0" "$@"
fi

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BOLD='\033[1m'; DIM='\033[2m'; NC='\033[0m'

PASS=0
FAIL=0
declare -a FAILURES=()

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

report() {
  local label=$1 value=$2
  printf "  %-86s " "$label"
  if [[ $value == ok ]]; then
    printf "${GREEN}✓ PASS${NC}\n"
    PASS=$((PASS + 1))
  else
    printf "${RED}✗ FAIL${NC}\n"
    FAIL=$((FAIL + 1))
    FAILURES+=("$label|$value")
  fi
}
expect() { report "$1" "$([[ $3 == "$2" ]] && echo ok || echo "want '${2//$'\n'/; }', got '${3//$'\n'/; }'")"; }

echo ""
echo -e "${BOLD}=== driftwm module contract (eval) ===${NC}"
if nix eval --json --impure --file "$SCENARIO" results >"$WORK/results.json" 2>"$WORK/err"; then
  n=0
  while IFS=$'\t' read -r check value; do
    n=$((n + 1))
    report "$check" "$value"
  done < <(jq -r 'to_entries[] | [.key, .value] | @tsv' "$WORK/results.json")
  ((n >= 20)) || report "at least 20 contract checks" "only $n"
else
  report "evaluate results" "EVAL ERROR: $(grep -E 'error:' "$WORK/err" | head -3 | tr '\n' ' ')"
fi

echo ""
echo -e "${BOLD}=== driftwm-startup.sh against a stub driftwm ===${NC}"

STUBS="$WORK/bin"
mkdir -p "$STUBS"

cat >"$STUBS/driftwm" <<'STUB'
#!/usr/bin/env bash
[[ $1 == msg ]] || exit 64
shift
if [[ "$*" == "--json state" ]]; then
  if [[ -e $DW/ipc-down ]]; then
    n=$(cat "$DW/ipc-down")
    ((n > 0)) || { rm "$DW/ipc-down"; }
    if [[ -e $DW/ipc-down ]]; then
      echo $((n - 1)) >"$DW/ipc-down"
      exit 1
    fi
  fi
  jq -c 'if .want == null or .lag == null then .
    elif .lag > 0 then .lag -= 1
    else .position = [.position[0] + (.want[0] - .size[0]) / 2, .position[1] - (.want[1] - .size[1]) / 2] | .size = .want | .want = null end' \
    "$DW/windows" >"$DW/w" && mv "$DW/w" "$DW/windows"
  jq -cn --slurpfile w "$DW/windows" --rawfile a "$DW/active" --rawfile o "$DW/outputs" \
    '{Ok:{State:{windows:$w,outputs:[$o | split("\n")[] | select(length > 0) | {name:., active:(. == ($a | rtrimstr("\n")))}]}}}'
  exit
fi
echo "$*" >>"$DW/calls"
# like driftwm: a resize is granted at once, drawn $DW/lag polls later with the top left corner
# kept, and a move centres the size drawn so far
win() { jq -c --argjson i "$1" "${@:3}" "if .id == \$i then $2 else . end" "$DW/windows" >"$DW/w" && mv "$DW/w" "$DW/windows"; }
case $1 in
  move | resize)
    left=$(cat "$DW/$1-fail" 2>/dev/null || echo 0)
    if ((left > 0)); then
      echo $((left - 1)) >"$DW/$1-fail"
      exit 1
    fi
    if [[ $1 == move ]]; then
      win "$3" '.position = [$x, $y]' --argjson x "$4" --argjson y "$5"
    else
      win "$3" '.want = [$x, $y] | .lag = $l' --argjson x "$4" --argjson y "$5" --argjson l "$(cat "$DW/lag" 2>/dev/null || echo 0)"
    fi
    echo "$4 $5"
    ;;
  action)
    [[ $2 == send-cursor-to-output ]] || exit 64
    if [[ -s $DW/dir-$3 ]]; then cp "$DW/dir-$3" "$DW/active"; fi
    ;;
  camera | zoom) echo "$* @ $(cat "$DW/active")" >>"$DW/views" ;;
  focus) ;;
  *) exit 64 ;;
esac
STUB

cat >"$STUBS/openwin" <<'STUB'
#!/usr/bin/env bash
# openwin ID APP_ID [is_widget]
if [[ -e $DW/push ]]; then
  jq -c --slurpfile p "$DW/push" '.position[1] += $p[0]' "$DW/windows" >"$DW/w" && mv "$DW/w" "$DW/windows"
fi
echo "launch $2" >>"$DW/launched"
jq -cn --argjson i "$1" --arg a "$2" --argjson w "${3:-false}" '{id:$i,app_id:$a,is_widget:$w,position:[0,0],size:[900,700]}' >>"$DW/windows"
STUB
chmod +x "$STUBS"/*
{ echo 'set -euo pipefail'; cat "$SCRIPT"; } >"$WORK/startup.sh"

new_state() {
  S="$WORK/$1"
  mkdir -p "$S"
  : >"$S/calls"
  : >"$S/views"
  : >"$S/launched"
  echo '{"id":1,"app_id":"one","is_widget":false,"position":[0,0],"size":[900,700]}' >"$S/windows"
  printf 'DP-1\nDP-2\n' >"$S/outputs"
  echo DP-1 >"$S/active"
  echo DP-2 >"$S/dir-left"
  echo DP-1 >"$S/dir-right"
}

run() {
  printf '%s' "$1" >"$S/conf.json"
  DW=$S PATH="$STUBS:$PATH" DRIFTWM_STARTUP_IPC_TRIES=${IPC_TRIES:-5} DRIFTWM_STARTUP_WINDOW_TRIES=5 DRIFTWM_STARTUP_POLL=0.05 DRIFTWM_STARTUP_SIZE_TRIES=8 DRIFTWM_STARTUP_SIZE_POLL=0.02 \
    timeout 60 bash "$WORK/startup.sh" "$S/conf.json" >"$S/out" 2>&1
  RC=$?
}

app() {
  jq -cn --arg c "$1" --arg p "${2:-}" --argjson x "${3:-null}" --argjson y "${4:-null}" --argjson w "${5:-null}" --argjson h "${6:-null}" \
    '{command:$c,appId:(if $p == "" then null else $p end),delay:0,x:$x,y:$y,width:$w,height:$h}'
}
conf() { jq -cn --argjson a "[$1]" --argjson c "${2:-[]}" '{apps:$a,cameras:$c}'; }
calls() { cat "$S/calls"; }

new_state place
run "$(conf "$(app 'openwin 5 noise; openwin 6 widget true; openwin 2 one' '^(one|widget)$' 10 -20 300 200),$(app 'openwin 3 two' '' 40 50),$(app 'openwin 4 three')")"
expect "placement: exit 0" 0 "$RC"
expect "placement: matching new window resized then moved, null appId takes the first new one, no position no move" \
  $'resize --id 2 300 200\nmove --id 2 10 -20\nmove --id 3 40 50\nfocus --id 2' "$(calls)"
expect "placement: apps launched in order" $'launch noise\nlaunch widget\nlaunch one\nlaunch two\nlaunch three' "$(cat "$S/launched")"

new_state missing-window
run "$(conf "$(app 'true' '^never$' 1 1),$(app 'openwin 3 two' '^two$' 40 50)")"
expect "window never appears: the next app is still placed, exit 0" $'0\nmove --id 3 40 50\nfocus --id 3' "$RC"$'\n'"$(calls)"
report "window never appears: it is logged" "$(grep -Fq "no window appeared for 'true'" "$S/out" && echo ok || cat "$S/out")"

new_state retry
echo 2 >"$S/move-fail"
run "$(conf "$(app 'openwin 3 two' '' 40 50)")"
expect "move refused twice: retried until it succeeds" 3 "$(grep -c '^move ' "$S/calls")"
new_state retry-never
echo 99 >"$S/resize-fail"
run "$(conf "$(app 'openwin 3 two' '' 40 50 300 200)")"
expect "resize always refused: bounded at 6 tries, window still moved, exit 0" "0 6 1" "$RC $(grep -c '^resize ' "$S/calls") $(grep -c '^move ' "$S/calls")"

where() { jq -r --argjson i "$1" 'select(.id == $i) | "\(.position | join(" ")) \(.size | join(" "))"' "$S/windows"; }
new_state slow-repaint
echo 4 >"$S/lag"
run "$(conf "$(app 'openwin 3 two' '' 40 50 300 200)")"
expect "app repaints late: moved once, only after the new size is drawn, and ends on target" "40 50 300 200 1" "$(where 3) $(grep -c '^move ' "$S/calls")"
new_state never-resizes
echo 9999 >"$S/lag"
run "$(conf "$(app 'openwin 3 two' '' 40 50 300 200)")"
expect "app never takes the size: bounded, logged, still centred on target, exit 0" "0 40 50 900 700" "$RC $(where 3)"
report "app never takes the size: it is logged" "$(grep -Fq 'did not take the size 300 200' "$S/out" && echo ok || cat "$S/out")"
new_state pushed
echo 359 >"$S/push"
run "$(conf "$(app 'openwin 3 two' '' 40 50 300 200),$(app 'openwin 4 three' '' 400 50 300 200)")"
expect "a window opening pushes the others: the placed one returns, the user's own is not touched" "40 50 300 200/0" "$(where 3)/$(grep -c -- '--id 1 ' "$S/calls")"

cams='[{"output":"DP-2","x":-2200,"y":0},{"output":"DP-1","x":0,"y":5}]'
new_state cameras
run "$(conf "$(app 'openwin 3 two')" "$cams")"
expect "cameras: each view is set on its own monitor, pointer ends on the last one" \
  $'camera -2200 0 @ DP-2\nzoom 1 @ DP-2\ncamera 0 5 @ DP-1\nzoom 1 @ DP-1\n0 DP-1' "$(cat "$S/views")"$'\n'"$RC $(cat "$S/active")"
report "cameras: no window focus once cameras are set" "$(grep -q '^focus ' "$S/calls" && echo "focused: $(calls | tr '\n' ' ')" || echo ok)"

new_state missing-monitor
echo DP-1 >"$S/outputs"
run "$(conf "" "$cams")"
expect "missing monitor: its camera is skipped, the other is set, exit 0" $'camera 0 5 @ DP-1\nzoom 1 @ DP-1\n0' "$(cat "$S/views")"$'\n'"$RC"
report "missing monitor: it is logged" "$(grep -Fq 'monitor DP-2 not present' "$S/out" && echo ok || cat "$S/out")"

new_state unreachable-monitor
rm "$S/dir-left"
run "$(conf "" "$cams")"
expect "pointer cannot reach a monitor: camera skipped instead of moving the wrong view" $'camera 0 5 @ DP-1\nzoom 1 @ DP-1\n0' "$(cat "$S/views")"$'\n'"$RC"

new_state ipc-down
echo 999 >"$S/ipc-down"
run "$(conf "$(app 'openwin 3 two')")"
expect "IPC never answers: exit 1 after the timeout, nothing launched" "1 0" "$RC $(wc -l <"$S/launched")"
new_state ipc-late
echo 3 >"$S/ipc-down"
IPC_TRIES=20 run "$(conf "$(app 'openwin 3 two' '' 40 50)")"
expect "IPC answers late: startup waits and then places" $'0\nmove --id 3 40 50\nfocus --id 3' "$RC"$'\n'"$(calls)"

echo ""
echo -e "${BOLD}=== the generated startup config drives the script ===${NC}"
if nix eval --raw --impure --file "$SCENARIO" startupConfigDrv >"$WORK/drv" 2>"$WORK/err" &&
  generated=$(nix build --no-link --print-out-paths "$(cat "$WORK/drv")^out" 2>"$WORK/err"); then
  new_state generated
  sed 's/"command":"app-one"/"command":"openwin 7 one"/; s/"command":"app-two"/"command":"openwin 8 two"/' "$generated" >"$S/generated.json"
  run "$(cat "$S/generated.json")"
  expect "options reach the script: size, position, camera" \
    $'resize --id 7 300 200\nmove --id 7 10 -20\naction send-cursor-to-output left\ncamera -2200 0\nzoom 1\n0' "$(calls)"$'\n'"$RC"
else
  report "realise the generated startup config" "$(tail -3 "$WORK/err" | tr '\n' ' ')"
fi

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
