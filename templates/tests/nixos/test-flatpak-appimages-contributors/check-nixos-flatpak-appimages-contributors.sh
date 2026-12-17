#!/usr/bin/env bash
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
export FLAKE_ROOT="${FLAKE_ROOT:-$REPO_ROOT}"

RED='\033[0;31m'; GREEN='\033[0;32m'; BOLD='\033[1m'; NC='\033[0m'
PASS=0; FAIL=0
declare -a FAILURES=()

echo ""
echo -e "${BOLD}=== flatpak and appimages contributors (minimal fixtures) ===${NC}"

stderr_file=$(mktemp)
if ! json=$(nix eval --json --impure --file "$DIR/01-scenario-flatpak-appimages-contributors.nix" 2>"$stderr_file"); then
  printf "  ${RED}✗ eval error${NC}\n"
  ((FAIL++)) || true
  FAILURES+=("contributor fixtures: evaluation|$(grep -E 'error:' "$stderr_file" | head -3)")
else
  while IFS=$'\t' read -r name result; do
    printf "  %-60s " "$name"
    if [[ "$result" == "ok" ]]; then
      printf "${GREEN}✓ PASS${NC}\n"; ((PASS++)) || true
    else
      printf "${RED}✗ FAIL${NC}\n"; ((FAIL++)) || true
      FAILURES+=("$name|$result")
    fi
  done < <(jq -r 'to_entries[] | [.key, .value] | @tsv' <<<"$json")
fi
rm -f "$stderr_file"

echo ""
echo -e "${BOLD}Result: ${GREEN}${PASS} passed${NC}, ${RED}${FAIL} failed${NC}"
if ((FAIL > 0)); then
  for f in "${FAILURES[@]}"; do echo -e "  ${RED}✗${NC} ${f%%|*}: ${f#*|}"; done
  exit 1
fi
