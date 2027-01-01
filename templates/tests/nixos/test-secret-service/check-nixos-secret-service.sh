#!/usr/bin/env bash
# Single Secret Service design on the real nixos-desktop, nixos-laptop and an every-compositor fixture host (base + every specialisation), eval only.
# Plus minimal-fixture positive cases and controls for browser pinning.
#
# Usage:
#   bash check-nixos-secret-service.sh

set -uo pipefail
# Full stderr of every failing nix call goes into the test log (CI artifact + local
# ~/.local/state/nix-tests/); a no-op unless run via run-test.py. See the file.
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
export FLAKE_ROOT="${FLAKE_ROOT:-$REPO_ROOT}"
SCENARIO="$DIR/01-scenario-secret-service.nix"
FIXTURE="$DIR/02-scenario-fixture-browsers.nix"
RYOKU_FIXTURE="$DIR/03-scenario-fixture-ryoku-portal.nix"
HOSTS=(nixos-desktop nixos-laptop wm-fixture)

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BOLD='\033[1m'; DIM='\033[2m'; NC='\033[0m'

PASS=0
FAIL=0
declare -a FAILURES=()

pass() { printf "${GREEN}✓ ok${NC}\n"; PASS=$((PASS + 1)); }
fail() { printf "${RED}✗ fail${NC}\n"; FAIL=$((FAIL + 1)); FAILURES+=("$1|$2"); }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

for h in "${HOSTS[@]}"; do
  (
    HOST=$h nix eval --raw --impure --file "$SCENARIO" report >"$WORK/$h.report" 2>"$WORK/$h.err" &&
      HOST=$h nix eval --raw --impure --file "$SCENARIO" configs >"$WORK/$h.configs" 2>>"$WORK/$h.err"
    echo $? >"$WORK/$h.rc"
  ) &
done
(FLAKE_ROOT="$FLAKE_ROOT" nix eval --raw --impure --file "$FIXTURE" report >"$WORK/fixture.report" 2>"$WORK/fixture.err"; echo $? >"$WORK/fixture.rc") &
(FLAKE_ROOT="$FLAKE_ROOT" nix eval --raw --impure --file "$RYOKU_FIXTURE" report >"$WORK/ryoku.report" 2>"$WORK/ryoku.err"; echo $? >"$WORK/ryoku.rc") &
wait

echo ""
echo -e "${BOLD}=== single Secret Service (gnome-keyring) ===${NC}"

for h in "${HOSTS[@]}"; do
  echo ""
  echo -e "${BOLD}$h${NC} ${DIM}($(cat "$WORK/$h.configs" 2>/dev/null))${NC}"
  if [[ $(cat "$WORK/$h.rc") -ne 0 ]]; then
    printf "  %-70s " "evaluate $h"
    fail "$h: evaluate" "EVAL ERROR: $(grep -E 'error:' "$WORK/$h.err" | head -3 | tr '\n' ' ')"
    continue
  fi
  n=$(wc -w <"$WORK/$h.configs")
  printf "  %-70s " "base plus at least one specialisation evaluated"
  if [[ $n -ge 2 ]]; then pass; else fail "$h: specialisations" "only $n config(s) evaluated"; fi
  while IFS=$'\t' read -r label result; do
    [[ -z $label ]] && continue
    printf "  %-70s " "$label"
    if [[ $result == ok ]]; then pass; else fail "$h: $label" "$result"; fi
  done <"$WORK/$h.report"
done

echo ""
echo -e "${BOLD}minimal fixtures (browser pinning positive cases and controls)${NC}"
if [[ $(cat "$WORK/fixture.rc") -ne 0 ]]; then
  printf "  %-70s " "evaluate fixtures"
  fail "fixtures: evaluate" "EVAL ERROR: $(grep -E 'error:' "$WORK/fixture.err" | head -3 | tr '\n' ' ')"
else
  while IFS=$'\t' read -r label result; do
    [[ -z $label ]] && continue
    printf "  %-70s " "$label"
    if [[ $result == ok ]]; then pass; else fail "fixtures: $label" "$result"; fi
  done <"$WORK/fixture.report"
fi

echo ""
echo -e "${BOLD}ryoku portal fixture (spec on the minimal fixture host, with controls)${NC}"
if [[ $(cat "$WORK/ryoku.rc") -ne 0 ]]; then
  printf "  %-70s " "evaluate ryoku portal fixture"
  fail "ryoku fixture: evaluate" "EVAL ERROR: $(grep -E 'error:' "$WORK/ryoku.err" | head -3 | tr '\n' ' ')"
else
  while IFS=$'\t' read -r label result; do
    [[ -z $label ]] && continue
    printf "  %-70s " "${label:0:70}"
    if [[ $result == ok ]]; then pass; else fail "ryoku fixture: $label" "$result"; fi
  done <"$WORK/ryoku.report"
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
