#!/usr/bin/env bash
# Usage:
#   bash check-nixos-waybar-calendar.sh

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
SRC="${CAL_SRC:-$REPO_ROOT/modules/nixos/programs/waybar/calendar-popup.py}"

if [[ -z ${WCAL_INNER:-} ]]; then
  WCAL_INNER=1 exec nix shell --inputs-from "$REPO_ROOT" nixpkgs#python3 nixpkgs#bash nixpkgs#coreutils -c bash "$0" "$@"
fi

exec python3 -I -B "$DIR/calendar_popup_checks.py" "$SRC"
