#!/usr/bin/env bash
# Host Nerd Font option: resolution on NixOS, darwin and standalone home, generated list, generator safety.
# Usage: bash check-common-host-font.sh

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
SCENARIO="$DIR/01-scenario-host-font.nix"

PASS=0
FAIL=0

report() {
  if [[ "$2" == "ok" ]]; then
    printf '  ok    %s\n' "$1"
    PASS=$((PASS + 1))
  else
    printf '  FAIL  %s\n        %s\n' "$1" "$2"
    FAIL=$((FAIL + 1))
  fi
}

evaluate() {
  FLAKE_ROOT="$REPO_ROOT" nix eval --impure --file "$SCENARIO" "$@"
}

echo "=== host font ==="

if json=$(evaluate --json --apply 'r: removeAttrs r [ "probe-home-non-nerd" "probe-home-multi" "probe-home-control" ]'); then
  while IFS=$'\t' read -r name result; do
    report "$name" "$result"
  done < <(python3 -c 'import json,sys; [print(k, v.replace("\n", " "), sep="\t") for k, v in json.load(sys.stdin).items()]' <<<"$json")
else
  report "scenario evaluation" "FAIL: evaluation error, see stderr above"
fi

# home-manager aborts the evaluation on a failed assertion
probe() {
  local attr="$1" label="$2" message="$3" err
  err=$(mktemp)
  if evaluate --raw "$attr" >/dev/null 2>"$err"; then
    report "$label" "FAIL: evaluation succeeded"
  elif grep -qF "$message" "$err"; then
    report "$label" ok
  else
    cat "$err" >&2
    report "$label" "FAIL: failed without '$message'"
  fi
  rm -f "$err"
}

if evaluate --raw probe-home-control >/dev/null; then
  report "home-probe-control" ok
else
  report "home-probe-control" "FAIL: a valid font does not evaluate"
fi
probe probe-home-non-nerd home-non-nerd-asserts '"dejavu_fonts" is not a Nerd Font'
probe probe-home-multi home-multi-family-asserts 'has several families and no default one'

for check in no-hardcoded-font mac-casks-follow generator-safe; do
  report "$check" "$(python3 -I "$DIR/assert_static.py" "$REPO_ROOT" "$check" || echo 'FAIL: checker crashed')"
done

echo ""
echo "passed: $PASS  failed: $FAIL"
[[ $FAIL -eq 0 && $PASS -gt 0 ]]
