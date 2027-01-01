#!/usr/bin/env bash
# Usage:
#   bash check-nixos-waybar-panel.sh

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
MODULES="$REPO_ROOT/modules/nixos"

if [[ -z ${WPN_INNER:-} ]]; then
  WPN_INNER=1 exec nix shell --inputs-from "$REPO_ROOT" nixpkgs#python3 nixpkgs#bash nixpkgs#coreutils nixpkgs#procps nixpkgs#util-linux -c bash "$0" "$@"
fi

exec python3 -I -B "$DIR/panel_checks.py" \
  "${PANEL_SH:-$MODULES/programs/waybar/panel.sh}" \
  "$MODULES/services/airplane/airplane.sh" \
  "$MODULES/programs/waybar/calendar-popup.py" \
  "$MODULES/programs/waybar/control-center.py" \
  "$MODULES/programs/waybar/shelf/shelf.py"
