#!/usr/bin/env bash
# Specialization contract checker.
# Verifies that each specialization's lib.mkForce overrides actually land —
# checks myconfig option values and key config artifacts (autostart entries,
# shell aliases, scripts in home.packages) within each specialization's config.
#
# Usage:
#   bash check-nixos-spec-contract.sh

set -euo pipefail
# Full stderr of every failing nix call goes into the test log (CI artifact + local
# ~/.local/state/nix-tests/); a no-op unless run via run-test.py. See the file.
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BOLD='\033[1m'; DIM='\033[2m'; NC='\033[0m'

PASS=0
FAIL=0
declare -a FAILURES=()

run_check() {
  local attr="$1" label="$2"
  printf "  %-62s " "$label"
  local result stderr_file
  stderr_file=$(mktemp)
  if result=$(nix eval --raw --impure --option allow-import-from-derivation false --file "$DIR/01-scenario-spec-contract.nix" "$attr" 2>"$stderr_file"); then
    if [[ "$result" == "ok" ]]; then
      printf "${GREEN}✓ ok${NC}\n"
      ((PASS++)) || true
    else
      printf "${RED}✗ fail${NC}\n"
      ((FAIL++)) || true
      FAILURES+=("$label|CHECK FAILED|$result")
    fi
  else
    printf "${RED}✗ eval error${NC}\n"
    ((FAIL++)) || true
    local excerpt
    excerpt=$(cat "$stderr_file" | grep -E "error:|missing|not available|undefined variable" | head -3 | tr '\n' '~')
    FAILURES+=("$label|EVAL ERROR|$excerpt")
  fi
  rm -f "$stderr_file"
}

echo ""
echo -e "${BOLD}=== Specialization contract check ===${NC}"
echo -e "${DIM}Verifies that specialization lib.mkForce overrides are effective.${NC}"
echo ""

echo -e "${BOLD}guest${NC}"
run_check "check-guest-hyprland-disabled"  "hyprland.enable == false"
run_check "check-guest-stylix-disabled"    "myconfig.stylix.enable == false"
run_check "check-guest-bluetooth-disabled" "bluetooth.enable == false"
run_check "check-guest-swaync-disabled"    "services.swaync.enable == false"
run_check "check-guest-hypridle-disabled"  "services.hypridle.enable == false"
run_check "check-guest-coffee-disabled"    "services.coffee.enable == false"
run_check "check-guest-claude-code-disabled"     "programs.claude-code.enable == false"
run_check "check-guest-claude-desktop-disabled"  "programs.claude-desktop.enable == false"
run_check "check-guest-codex-disabled"           "programs.codex.enable == false"
run_check "check-guest-herdr-disabled"           "programs.herdr.enable == false"
run_check "check-guest-headroom-disabled"        "programs.headroom.enable == false"
run_check "check-guest-headroom-unit-absent"     "headroom-proxy user unit absent"
run_check "check-guest-claude-wrappers-disabled" "krit.programs.claude-code-wrappers.enable == false"
run_check "check-guest-tailscale-disabled"       "myconfig.services.tailscale.enable == false"
run_check "check-guest-tailscale-service-off"    "services.tailscale.enable == false"
run_check "check-guest-localsend-disabled"       "services.localsend.enable == false"
run_check "check-guest-openssh-disabled"         "services.openssh.enable == false"
run_check "check-guest-avahi-disabled"           "services.avahi.enable == false"
run_check "check-guest-docker-disabled"          "virtualisation.docker.enable == false"
run_check "check-guest-podman-disabled"          "virtualisation.podman.enable == false"
run_check "check-guest-allowed-users"            "nix.settings.allowed-users == [ user ]"
run_check "check-guest-pat-token-mode"           "sops PAT secret mode == 0400"
run_check "check-guest-no-linger-persistence"    "persistence lacks /var/lib/systemd/linger"
run_check "check-guest-extra-groups"             "guest extraGroups == audio, video"
run_check "check-guest-no-zenity-system-package" "zenity not in systemPackages"
run_check "check-guest-welcome-desktop"    "labwc autostart runs guest-welcome, no .desktop entry"

echo ""
echo -e "${BOLD}deep-focus${NC}"
run_check "check-deepfocus-swaync-enabled"           "services.swaync.enable == true"
run_check "check-deepfocus-hyprland-dnd"             "hyprland execOnce has swaync-client -dn"
run_check "check-deepfocus-niri-dnd"                 "niri execOnce has swaync-client -dn"
run_check "check-deepfocus-mango-dnd"                "mango execOnce has swaync-client -dn"
run_check "check-deepfocus-mango-no-distractions"    "mango execOnce: no zapfast/youtube"
run_check "check-deepfocus-driftwm-staged"          "driftwm startupApps: focus apps + DND, no zapfast/youtube, no cameras"
run_check "check-guest-driftwm-disabled"  "guest: driftwm.enable == false"
run_check "check-safemode-driftwm-disabled"  "safemode: driftwm.enable == false"
run_check "check-securetravel-driftwm-disabled"  "securetravel: driftwm.enable == false"
run_check "check-entertainment-driftwm-disabled"  "entertainment: driftwm.enable == false"
run_check "check-home-driftwm-enabled"   "home: driftwm.enable stays true"
run_check "check-school-driftwm-disabled"  "school: driftwm.enable == false"

echo ""
echo -e "${BOLD}safe-mode${NC}"
run_check "check-safemode-stylix-disabled"      "myconfig.stylix.enable == false"
run_check "check-safemode-shell-bash"           "constants.shell == 'bash'"
run_check "check-safemode-terminal-xterm"       "constants.terminal.name == 'xterm'"
run_check "check-safemode-fastfetch-disabled" "fastfetch.enable == false"
run_check "check-safemode-hyprland-disabled"    "hyprland.enable == false"
run_check "check-safemode-xserver-enabled"      "services.xserver.enable == true"
run_check "check-safemode-tag"                  "tag safemode-tty"
run_check "check-safemode-icewm-enabled"        "icewm.enable == true"
run_check "check-safemode-startx-enabled"       "startx.enable == true"
run_check "check-safemode-xinitrc-has-icewm"    ".xinitrc contains 'icewm-session'"
run_check "check-safemode-alias-start-icewm"    "shellAliases.start-icewm == 'startx'"


echo ""
echo -e "${BOLD}secure-travel${NC}"
run_check "check-securetravel-bluetooth-radio-off-at-boot" "bluetooth.powerOnBoot == false"
run_check "check-securetravel-bluetooth-available"  "bluetooth + blueman still enabled"
run_check "check-securetravel-hyprland-disabled"   "hyprland.enable == false"
run_check "check-securetravel-tailscale-enabled"   "tailscale on (the VPN)"
run_check "check-securetravel-tailscale-no-open-firewall" "tailscale.openFirewall == false"
run_check "check-securetravel-no-trusted-interfaces" "firewall.trustedInterfaces == [ lo ] (loopback only, no tailscale0)"
run_check "check-securetravel-localsend-disabled"  "services.localsend.enable == false"
run_check "check-securetravel-coffee-disabled"     "services.coffee.enable == false"
run_check "check-securetravel-nix-ld-disabled"     "programs.nix-ld.enable == false"
run_check "check-securetravel-claude-code-disabled"     "programs.claude-code.enable == false"
run_check "check-securetravel-claude-desktop-disabled"  "programs.claude-desktop.enable == false"
run_check "check-securetravel-codex-disabled"           "programs.codex.enable == false"
run_check "check-securetravel-herdr-disabled"           "programs.herdr.enable == false"
run_check "check-securetravel-headroom-disabled"        "programs.headroom.enable == false"
run_check "check-securetravel-headroom-unit-absent"     "headroom-proxy user unit absent"
run_check "check-securetravel-claude-wrappers-disabled" "krit.programs.claude-code-wrappers.enable == false"
run_check "check-securetravel-zen-disabled"        "programs.zen.browser.enable == false"
run_check "check-securetravel-browser-constant"    "constants.browser == librewolf"
run_check "check-securetravel-gnome-enabled"       "programs.gnome.enable == true"
run_check "check-securetravel-exitnode-warn-unit"  "user service+timer exit node warn"
run_check "check-securetravel-trayscale-installed" "trayscale in krit home.packages"
run_check "check-securetravel-no-dispatcher-killswitch" "no root NM dispatcher script"

echo ""
echo -e "${BOLD}entertainment${NC}"
run_check "check-entertainment-kde-enabled"        "programs.kde.enable == true"
run_check "check-entertainment-hyprland-disabled"  "programs.hyprland.enable == false"

echo ""
echo -e "${BOLD}school${NC}"
run_check "check-school-browser-constant"  "constants.browser == 'zen-beta'"
run_check "check-school-user-constant"     "constants.user == 'krit-school' (own account)"
run_check "check-school-editor-constant"   "constants.editor == 'nvim'"
run_check "check-school-setup-script"      "school-distrobox-setup in home.packages"
run_check "check-school-check-script"      "school-distrobox-check in home.packages"
run_check "check-school-clear-script"      "school-distrobox-clear in home.packages"

echo ""
echo -e "${BOLD}home${NC}"
run_check "check-home-monitors" "hyprland.monitors set, enabled ones with output+mode"

echo ""
echo -e "${BOLD}ryoku${NC}"
run_check "check-ryoku-forced-off-programs"       "19 programs.* forced off (base twin has them on)"
run_check "check-ryoku-forced-off-services"       "8 services.* forced off (base twin has them on)"
run_check "check-ryoku-forced-off-system"         "qt, bluetooth forced off"
run_check "check-ryoku-theme-catppuccin-off"      "constants.theme.catppuccin == false"
run_check "check-ryoku-base-has-no-ryoku"         "programs.ryoku only enabled in the spec"
run_check "check-ryoku-user-constant"             "constants.user == '<base>-ryoku'"
run_check "check-ryoku-default-compositor"        "programs.ryoku.defaultCompositor == hyprland"
run_check "check-ryoku-services-stay-on"          "audio, pipewire, keyring, polkit, NM, sddm, PPD, gsr stay on"
run_check "check-ryoku-sddm-ryoku-theme"          "sddm theme 'ryoku' (base twin: astronaut)"
run_check "check-ryoku-power-profiles-daemon-on"  "power-profiles-daemon on (base twin: forced off)"
run_check "check-ryoku-sessions-present"          "ryoku-hyprland/-niri offered, no ryoku-umbriel"

echo ""
echo -e "${DIM}──────────────────────────────────────────────────────────────────────${NC}"

if [[ $FAIL -eq 0 ]]; then
  echo -e "${GREEN}${BOLD}All $PASS checks passed.${NC}"
  exit 0
fi

echo -e "${RED}${BOLD}FAILURES ($FAIL of $((PASS + FAIL))):${NC}"
echo ""
for entry in "${FAILURES[@]}"; do
  IFS="|" read -r label kind err <<< "$entry"
  echo -e "  ${RED}✗${NC} ${BOLD}$label${NC}"
  echo -e "    ${YELLOW}→ $kind${NC}"
  if [[ -n "$err" ]]; then
    echo "$err" | tr '~' '\n' | while IFS= read -r line; do
      [[ -n "$line" ]] && echo -e "      ${DIM}$line${NC}" || true
    done
  fi
done
echo ""
exit 1
