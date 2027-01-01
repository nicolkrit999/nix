#!/usr/bin/env bash
set -uo pipefail
# Full stderr of every failing nix call goes into the test log (CI artifact + local
# ~/.local/state/nix-tests/); a no-op unless run via run-test.py. See the file.
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
export FLAKE_ROOT="${FLAKE_ROOT:-$(cd "$DIR/../../../.." && pwd)}"

RED='\033[0;31m'; GREEN='\033[0;32m'; BOLD='\033[1m'; DIM='\033[2m'; NC='\033[0m'
PASS=0; FAIL=0
declare -a FAILURES=()

echo ""
echo -e "${BOLD}=== Tailscale contract ===${NC}"

echo ""
stderr_file=$(mktemp)
if ! json=$(nix eval --json --impure --file "$DIR/01-scenario-tailscale-contract.nix" 2>"$stderr_file"); then
  printf "  ${RED}✗ eval error${NC}\n"
  ((FAIL++)) || true
  FAILURES+=("fixture evaluation|$(grep -E 'error:' "$stderr_file" | head -3 | tr '\n' ' ')")
  json='{}'
fi
rm -f "$stderr_file"
report() {
  local prefix="$1" name result
  while IFS=$'\t' read -r name result; do
    printf "  %-52s " "$name"
    case "$result" in
      ok) printf "${GREEN}✓ PASS${NC}\n"; ((PASS++)) || true ;;
      off) printf "${DIM}- n/a (feature off)${NC}\n" ;;
      *)
        printf "${RED}✗ FAIL${NC}\n"; ((FAIL++)) || true
        FAILURES+=("$prefix$name|$result")
        ;;
    esac
  done < <(jq -r 'to_entries[] | [.key, .value] | @tsv' <<<"$2")
}
report "" "$json"

REAL=0
for dir in "$FLAKE_ROOT"/hosts/*/; do
  host="$(basename "$dir")"
  [[ $host == template-* ]] && continue
  kind=$(nix eval --raw --impure --expr "if (builtins.getFlake \"path:$FLAKE_ROOT\").nixosConfigurations ? \"$host\" then \"nixos\" else \"other\"" 2>/dev/null) || kind=error
  [[ $kind == other ]] && continue
  ((REAL++)) || true
  echo ""
  echo -e "${BOLD}${host} (real host)${NC}"
  stderr_file=$(mktemp)
  if ! json=$(HOST_UNDER_TEST="$host" nix eval --json --impure --file "$DIR/02-scenario-real-hosts.nix" 2>"$stderr_file"); then
    printf "  ${RED}✗ eval error${NC}\n"
    ((FAIL++)) || true
    FAILURES+=("$host: evaluation|$(grep -E 'error:' "$stderr_file" | head -3 | tr '\n' ' ')")
  else
    report "$host: " "$json"
  fi
  rm -f "$stderr_file"
done
if [[ $REAL -eq 0 ]]; then
  ((FAIL++)) || true
  FAILURES+=("real hosts|no NixOS host found under $FLAKE_ROOT/hosts")
fi

echo ""
if [[ $FAIL -eq 0 ]]; then
  echo -e "${GREEN}${BOLD}All $PASS checks passed.${NC}"
  exit 0
fi
echo -e "${RED}${BOLD}FAILURES ($FAIL of $((PASS + FAIL))):${NC}"
for entry in "${FAILURES[@]}"; do
  IFS="|" read -r label detail <<< "$entry"
  echo -e "  ${RED}✗${NC} ${BOLD}$label${NC}"
  [[ -n "$detail" ]] && echo -e "    ${DIM}$detail${NC}"
done
exit 1
