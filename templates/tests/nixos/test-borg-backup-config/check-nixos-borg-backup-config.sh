#!/usr/bin/env bash
# Real nixos-desktop and nixos-laptop borgmatic configs: excludes lint, sops wiring, repository, timer.
#
# Usage:
#   bash check-nixos-borg-backup-config.sh

set -uo pipefail
# Full stderr of every failing nix call goes into the test log (CI artifact + local
# ~/.local/state/nix-tests/); a no-op unless run via run-test.py. See the file.
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
export FLAKE_ROOT="${FLAKE_ROOT:-$REPO_ROOT}"
SCENARIO="$DIR/01-scenario-borg-backup-config.nix"
EXPORT="$DIR/02-excludes-export.nix"

if ! command -v jq >/dev/null || ! command -v borg >/dev/null; then
  exec nix shell --inputs-from "$REPO_ROOT" nixpkgs#jq nixpkgs#coreutils nixpkgs#borgbackup -c bash "$0" "$@"
fi

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BOLD='\033[1m'; DIM='\033[2m'; NC='\033[0m'

PASS=0
FAIL=0
declare -a FAILURES=()

echo ""
echo -e "${BOLD}=== borgmatic on the real nixos-desktop and nixos-laptop hosts ===${NC}"
echo ""

err=$(mktemp)
WORK=$(mktemp -d)
trap 'rm -rf "$err" "$WORK"' EXIT
if ! json=$(nix eval --json --impure --file "$SCENARIO" 2>"$err"); then
  echo -e "${RED}${BOLD}EVAL ERROR:${NC} $(grep -E 'error:' "$err" | head -3 | tr '\n' ' ')"
  exit 1
fi

while IFS=$'\t' read -r name result; do
  label=${name#check-}
  printf "  %-62s " "$label"
  if [[ $result == ok ]]; then
    printf "${GREEN}✓ ok${NC}\n"; PASS=$((PASS + 1))
  else
    printf "${RED}✗ fail${NC}\n"; FAIL=$((FAIL + 1)); FAILURES+=("$label|$result")
  fi
done < <(jq -r 'to_entries | sort_by(.key)[] | [.key, .value] | @tsv' <<<"$json")

KEEP=(
  .local/share/Steam/steamapps/compatdata/1/pfx/saves
  .local/share/Steam/userdata/1/config
  .local/share/Steam/config
  .local/share/bottles/bottles/Prefix/drive_c
  Games/Heroic/Prefixes/Game
  .local/share/PrismLauncher/instances/Inst/saves
  Games/LutrisGame/saves
)
DROP=(
  .local/share/Steam/steamapps/common/Game
  .local/share/Steam/steamapps/shadercache/1
  .local/share/Steam/steamapps/workshop/content
  .local/share/Steam/steamapps/downloading/1
  .local/share/lutris/runners/wine
  .local/share/lutris/runtime/dxvk
  .local/share/bottles/runners/soda
  .local/share/bottles/runtimes/runtime
  Games/Heroic/Game/data
)
TREE="$WORK/tree"
for p in "${KEEP[@]}" "${DROP[@]}"; do mkdir -p "$TREE/home/u/$(dirname "$p")"; : >"$TREE/home/u/$p"; done
export BORG_BASE_DIR="$WORK/borgbase"
borg init -e none "$WORK/repo" >/dev/null 2>&1
backed_up() { (cd "$TREE" && borg create --dry-run --list ${1:+--exclude-from "$1"} "$WORK/repo::t$RANDOM" home 2>&1) | sed -n 's|^. ||p' | sort; }
backed_up_all=$(backed_up)

excluded_by() {
  local file="$WORK/ex.$1" kept
  jq -r --arg k "$1" '.[$k][]' "$2" >"$file"
  kept=$(backed_up "$file")
  comm -23 <(echo "$backed_up_all") <(echo "$kept")
}

report() {
  local label=$1 ok=$2 detail=$3
  printf "  %-62s " "$label"
  if [[ $ok == 1 ]]; then printf "${GREEN}✓ ok${NC}\n"; PASS=$((PASS + 1))
  else printf "${RED}✗ fail${NC}\n"; FAIL=$((FAIL + 1)); FAILURES+=("$label|$detail"); fi
}

game_policy() {
  local label=$1 lost p missing=() wrongly=()
  lost=$(excluded_by "$2" "$3")
  for p in "${KEEP[@]}"; do grep -qxF "home/u/$p" <<<"$lost" && wrongly+=("$p"); done
  for p in "${DROP[@]}"; do grep -qxF "home/u/$p" <<<"$lost" || missing+=("$p"); done
  if [[ ${#wrongly[@]} -eq 0 ]]; then report "$label-game-saves-not-excluded" 1 ""
  else report "$label-game-saves-not-excluded" 0 "excluded by a real borg dry-run, saves would be lost: ${wrongly[*]}"; fi
  if [[ ${#missing[@]} -eq 0 ]]; then report "$label-game-redownloadables-excluded" 1 ""
  else report "$label-game-redownloadables-excluded" 0 "still backed up by a real borg dry-run: ${missing[*]}"; fi
}

if ! exp=$(nix eval --json --impure --file "$EXPORT" 2>"$err"); then
  echo -e "${RED}${BOLD}EVAL ERROR (excludes export):${NC} $(grep -E 'error:' "$err" | head -3 | tr '\n' ' ')"
  exit 1
fi
echo "$exp" >"$WORK/real.json"
game_policy desktop desktop "$WORK/real.json"
game_policy laptop laptop "$WORK/real.json"

printf '%s' '{"bad":["/home/*/.local/share/Steam"],"none":[]}' >"$WORK/planted.json"
bad_lost=$(excluded_by bad "$WORK/planted.json")
none_lost=$(excluded_by none "$WORK/planted.json")
report "selftest-detects-saves-excluded" "$(grep -qxF "home/u/${KEEP[0]}" <<<"$bad_lost" && echo 1 || echo 0)" "a blanket Steam exclude was not seen to drop compatdata"
report "selftest-detects-redownloadables-kept" "$([[ -z $none_lost ]] && echo 1 || echo 0)" "an empty exclude list still excluded paths"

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
