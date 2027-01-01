#!/usr/bin/env bash
# Built configs of several host fonts: every referenced family, file and glyph exists in what that config installs.
# Usage: bash check-nixos-host-font-built.sh

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"

echo "=== host font, built output ==="

if ! out=$(FLAKE_ROOT="$REPO_ROOT" nix build --impure --no-link --print-out-paths --file "$DIR/01-scenario-host-font-built.nix"); then
  echo "  FAIL  building the report, see stderr above"
  exit 1
fi

PASS=0
FAIL=0
while IFS=$'\t' read -r name result; do
  if [[ "$result" == "ok" ]]; then
    printf '  ok    %s\n' "$name"
    PASS=$((PASS + 1))
  else
    printf '  FAIL  %s\n        %s\n' "$name" "$result"
    FAIL=$((FAIL + 1))
  fi
done <"$out"

echo ""
echo "passed: $PASS  failed: $FAIL"
[[ $FAIL -eq 0 && $PASS -gt 0 ]]
