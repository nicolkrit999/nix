#!/usr/bin/env bash
# Usage:
#   bash check-nixos-waybar-shelf.sh

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
export FLAKE_ROOT="${FLAKE_ROOT:-$REPO_ROOT}"

if [[ -z ${WS_INNER:-} ]]; then
  WS_INNER=1 exec nix shell --inputs-from "$REPO_ROOT" nixpkgs#jq nixpkgs#python3 nixpkgs#bash nixpkgs#coreutils nixpkgs#gnused -c bash "$0" "$@"
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

if ! nix eval --json --impure --file "$DIR/01-scenario-waybar-shelf.nix" >"$WORK/drvs.json" 2>"$WORK/err"; then
  cat "$WORK/err" >&2
  echo "FAIL: scenario evaluation"
  exit 1
fi

build() {
  nix build --no-link --print-out-paths "$(jq -r --arg k "$1" '.[$k]' "$WORK/drvs.json")^out" 2>"$WORK/$1.err" ||
    { cat "$WORK/$1.err" >&2; echo ""; }
}

exec python3 -I -B "$DIR/shelf_checks.py" "${SHELF_DIR:-$REPO_ROOT/modules/nixos/programs/waybar/shelf}" "$(build popup)" "$(build plugin)"
