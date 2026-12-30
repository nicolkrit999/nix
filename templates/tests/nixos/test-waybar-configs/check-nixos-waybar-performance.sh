#!/usr/bin/env bash
# Usage:
#   bash check-nixos-waybar-performance.sh

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
SRC="${PERF_SRC:-$REPO_ROOT/modules/nixos/programs/waybar/performance.py}"
PANEL_SRC="${PANEL_SRC:-$REPO_ROOT/modules/nixos/services/sensor-panel/sensor-panel.py}"

if [[ -z ${WPF_INNER:-} ]]; then
  WPF_INNER=1 exec nix shell --inputs-from "$REPO_ROOT" nixpkgs#python3 nixpkgs#bash nixpkgs#coreutils -c bash "$0" "$@"
fi

exec python3 -I -B "$DIR/performance_checks.py" "$SRC" "$PANEL_SRC"
