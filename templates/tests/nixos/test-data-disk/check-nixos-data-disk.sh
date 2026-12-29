#!/usr/bin/env bash
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
export FLAKE_ROOT="${FLAKE_ROOT:-$REPO_ROOT}"

if ! command -v jq >/dev/null || ! command -v borg >/dev/null; then
  exec nix shell --inputs-from "$REPO_ROOT" nixpkgs#jq nixpkgs#coreutils nixpkgs#borgbackup -c bash "$0" "$@"
fi

RED='\033[0;31m'; GREEN='\033[0;32m'; BOLD='\033[1m'; NC='\033[0m'
PASS=0; FAIL=0
declare -a FAILURES=()

report() {
  local name=$1 result=$2
  printf "  %-60s " "$name"
  if [[ "$result" == "ok" ]]; then
    printf "${GREEN}✓ PASS${NC}\n"; PASS=$((PASS + 1))
  else
    printf "${RED}✗ FAIL${NC}\n"; FAIL=$((FAIL + 1)); FAILURES+=("$name|$result")
  fi
}

echo ""
echo -e "${BOLD}=== krit.services.data-disk (minimal fixtures) ===${NC}"

err=$(mktemp)
WORK=$(mktemp -d)
trap 'rm -rf "$err" "$WORK"' EXIT
if ! json=$(nix eval --json --impure --file "$DIR/01-scenario-data-disk.nix" 2>"$err"); then
  echo -e "${RED}${BOLD}EVAL ERROR:${NC} $(grep -E 'error:' "$err" | head -3 | tr '\n' ' ')"
  exit 1
fi
while IFS=$'\t' read -r name result; do
  report "$name" "$result"
done < <(jq -r '.checks | to_entries[] | [.key, .value] | @tsv' <<<"$json")

G=mnt/data/games
S=$G/SteamLibrary/steamapps
KEEP=(
  "$S/appmanifest_1.acf"
  "$S/compatdata/1/pfx/save"
  "$G/Games/Heroic/Prefixes/Game/save"
  "$G/Games/LutrisGame/drive_c/save"
  mnt/data/files/document
)
DROP=(
  "$S/common/Game/data"
  "$S/downloading/1/data"
  "$S/temp/1/data"
  "$S/shadercache/1/data"
  "$S/workshop/content/data"
  "$G/Games/Heroic/Game/data"
  "$G/Games/Heroic/PrefixesOld/data"
  "$G/.snapshots/1/data"
  "$G/Games/Heroic/Prefixes/.snapshots/1/data"
  mnt/data/files/.snapshots/1/data
)
TREE="$WORK/tree"
for p in "${KEEP[@]}" "${DROP[@]}"; do mkdir -p "$TREE/$(dirname "$p")"; : >"$TREE/$p"; done
export BORG_BASE_DIR="$WORK/borgbase"
borg init -e none "$WORK/repo" >/dev/null 2>&1
backed_up() { (cd "$TREE" && borg create --dry-run --list ${1:+--exclude-from "$1"} "$WORK/repo::t$RANDOM" mnt 2>&1) | sed -n 's|^. ||p' | sort; }
all=$(backed_up)
excluded_by() { comm -23 <(echo "$all") <(backed_up "$1"); }

jq -r '.excludes[]' <<<"$json" >"$WORK/real"
lost=$(excluded_by "$WORK/real")
wrongly=(); missing=()
for p in "${KEEP[@]}"; do
  if ! grep -qxF "$p" <<<"$all" || grep -qxF "$p" <<<"$lost"; then wrongly+=("$p"); fi
done
for p in "${DROP[@]}"; do grep -qxF "$p" <<<"$lost" || missing+=("$p"); done
report check-borg-keeps-saves-and-prefixes "$([[ ${#wrongly[@]} -eq 0 ]] && echo ok || echo "not backed up: ${wrongly[*]}")"
report check-borg-drops-redownloadables-and-snapshots "$([[ ${#missing[@]} -eq 0 ]] && echo ok || echo "still backed up: ${missing[*]}")"

printf '/%s\n' "$S" >"$WORK/blanket"
: >"$WORK/none"
report check-control-borg-blanket-exclude-is-seen "$(grep -qxF "${KEEP[1]}" <<<"$(excluded_by "$WORK/blanket")" && echo ok || echo "a blanket steamapps exclude was not seen to drop compatdata")"
report check-control-borg-empty-list-drops-nothing "$([[ -z $(excluded_by "$WORK/none") ]] && echo ok || echo "an empty exclude list still excluded paths")"

echo ""
echo -e "${BOLD}Result: ${GREEN}${PASS} passed${NC}, ${RED}${FAIL} failed${NC}"
if ((FAIL > 0)); then
  for f in "${FAILURES[@]}"; do echo -e "  ${RED}✗${NC} ${f%%|*}: ${f#*|}"; done
  exit 1
fi
