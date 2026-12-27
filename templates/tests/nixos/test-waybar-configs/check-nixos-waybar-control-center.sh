#!/usr/bin/env bash
# Usage:
#   bash check-nixos-waybar-control-center.sh

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
SRC="${CC_SRC:-$REPO_ROOT/modules/nixos/programs/waybar/control-center.py}"

if [[ -z ${WCC_INNER:-} ]]; then
  WCC_INNER=1 exec nix shell --inputs-from "$REPO_ROOT" nixpkgs#python3 nixpkgs#bash nixpkgs#coreutils -c bash "$0" "$@"
fi

exec python3 -I -B "$DIR/control_center_checks.py" "$SRC"
