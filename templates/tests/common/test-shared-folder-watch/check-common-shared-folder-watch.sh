#!/usr/bin/env bash
# Usage:
#   bash check-common-shared-folder-watch.sh

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
SCRIPT="$REPO_ROOT/modules/nixos/services/shared-folder-watch.py"

RED='\033[0;31m'; GREEN='\033[0;32m'; BOLD='\033[1m'; NC='\033[0m'
PASS=0
FAIL=0
declare -a FAILURES=()

record() {
  local label="$1" ok="$2" detail="${3:-}"
  printf "  %-72s " "$label"
  if [[ "$ok" == "1" ]]; then
    printf "${GREEN}PASS${NC}\n"
    ((PASS++)) || true
  else
    printf "${RED}FAIL${NC}\n"
    ((FAIL++)) || true
    FAILURES+=("$label|CHECK FAILED|$detail")
  fi
}

echo ""
echo -e "${BOLD}=== shared-folder-watch.py runtime behaviour (scratch dirs, no NixOS) ===${NC}"
echo ""

rc=0
out=$(python3 -I "$DIR/02-watcher-checks.py" "$SCRIPT" 2>&1) || rc=$?
rows=0
while IFS=$'\t' read -r status name detail; do
  [[ "$status" == "PASS" || "$status" == "FAIL" ]] || continue
  ((rows++)) || true
  record "$name" "$([[ "$status" == "PASS" ]] && echo 1 || echo 0)" "$detail"
done <<<"$out"
if [[ "$rows" -eq 0 || ( "$rc" -ne 0 && "$FAIL" -eq 0 ) ]]; then
  record "watcher checks ran" 0 "rc=$rc $(echo "$out" | tail -3 | tr '\n' '~')"
fi

echo ""
if [[ "$FAIL" -gt 0 ]]; then
  echo -e "${RED}${BOLD}$FAIL failed${NC}, $PASS passed"
  for f in "${FAILURES[@]}"; do echo "  - ${f//|/ :: }"; done
  exit 1
fi
echo -e "${GREEN}${BOLD}all $PASS passed${NC}"
