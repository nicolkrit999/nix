#!/usr/bin/env bash
# Secret wiring checker: sops secret names, paths, owners and consumers.
#
# Usage:
#   bash check-common-secret-wiring.sh

set -euo pipefail
# Full stderr of every failing nix call goes into the test log (CI artifact + local
# ~/.local/state/nix-tests/); a no-op unless run via run-test.py. See the file.
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"

RED='\033[0;31m'; GREEN='\033[0;32m'
BOLD='\033[1m'; DIM='\033[2m'; NC='\033[0m'

PASS=0
FAIL=0
declare -a FAILURES=()

run_check() {
  local attr="$1" label="$2"
  printf "  %-62s " "$label"
  local result stderr_file
  stderr_file=$(mktemp)
  if result=$(FLAKE_ROOT="$REPO_ROOT" nix eval --raw --impure --file "$DIR/01-scenario-secret-wiring.nix" "$attr" 2>"$stderr_file"); then
    if [[ "$result" == "ok" ]]; then
      printf "${GREEN}✓ PASS${NC}\n"
      ((PASS++)) || true
    else
      printf "${RED}✗ FAIL${NC}\n"
      ((FAIL++)) || true
      FAILURES+=("$label|CHECK FAILED|$result")
    fi
  else
    printf "${RED}✗ EVAL ERROR${NC}\n"
    ((FAIL++)) || true
    local excerpt
    excerpt=$(grep -E "error:|missing|not available|undefined variable|assertion" "$stderr_file" | head -3 | tr '\n' '~')
    FAILURES+=("$label|EVAL ERROR|$excerpt")
  fi
  rm -f "$stderr_file"
}

echo ""
echo -e "${BOLD}=== Secret wiring ===${NC}"
echo -e "${DIM}Secret names, paths, owners, sops files and their consumers on every host.${NC}"
echo ""

echo -e "${BOLD}claude-code MCP secrets${NC}"
run_check "check-mcp-secrets-declared"    "every mcpSecret is a sops secret (owner, /run/secrets path, file)"
run_check "check-mcp-secrets-gated-on-personal" "control: mcpSecrets declared only while claude-code-personal is enabled"
run_check "check-mcp-secrets-in-yaml"     "every mcpSecret key exists in the common sops yaml"
run_check "check-mcp-nas-home-wrapper"    "standalone home: claude wrapper exports mcpEnv only, no secret"
run_check "check-mcp-nas-launchers"        "standalone home: claude-mcp-* use HM sops path, no secret on argv"

echo ""
echo -e "${BOLD}binary caches and nix PAT${NC}"
run_check "check-cache-token-secrets"     "cachix/attic token secrets, public keys, netrc template"
run_check "check-attic-assertion-bites"   "control: attic assertion fires on an undeclared token"
run_check "check-github-pat-include"      "host sources !include the PAT and import the sops wiring"
run_check "check-control-host-source-lint-bites" "control: a host source without them is flagged"
run_check "check-host-sources-token-paths" "host authTokenPath values name a common yaml key"
run_check "check-github-pat-mode-consistent" "PAT secret mode equal on NixOS and Darwin"

echo ""
echo -e "${BOLD}sops files and keys${NC}"
run_check "check-yaml-key-lookup-bites"   "control: yaml key lookup finds/rejects keys"
run_check "check-sopsfiles-and-keys"      "fixtures: every secret (base and specs) has a sopsFile holding its key"
run_check "check-real-hosts-sopsfiles-and-keys" "real hosts: every declared secret has a sopsFile holding its key"
run_check "check-sopsfiles-spec-walk-bites" "control: spec walk covers the school secrets and reports a bogus key and a missing file"

echo ""
echo -e "${BOLD}consumers${NC}"
run_check "check-davfs-secrets-template"  "davfs-secrets template root:0600 with placeholders"
run_check "check-nas-wiring-nixos"        "enabled NAS consumers declare+wire their secrets, disabled ones none"
run_check "check-nas-wiring-fixture"      "minimal host with every NAS consumer on: wired; control: miswiring detected"
run_check "check-nas-secret-ownership-bites" "control: sshfs on/off toggles nas_ssh_key declaration and wiring"
run_check "check-nas-secrets-darwin"      "Darwin NAS modules have their secrets declared"
run_check "check-thunderbird-forced"      "thunderbird (fake accounts) template/secrets owners, files, keys"
run_check "check-thunderbird-profile-dirs" "thunderbird profile dirs: NixOS install -d, darwin mkdir/chown/chmod"
run_check "check-ssh-key-paths"           "github keys in base, school keys only in the school spec"
run_check "check-school-claude-secrets"   "school spec: claude-code-personal secrets owned by the school user, github/hevy keys absent"
run_check "check-personal-secrets-option" "personalSecrets=false: no ssh/api keys, tokens root-owned, nothing under the user"

echo ""
echo -e "${BOLD}=== Summary ===${NC}"
echo "  Passed: $PASS   Failed: $FAIL"
if [[ $FAIL -gt 0 ]]; then
  echo ""
  for f in "${FAILURES[@]}"; do
    IFS='|' read -r label kind detail <<<"$f"
    echo -e "  ${RED}$label [$kind]${NC}"
    echo "    ${detail//\~/$'\n    '}"
  done
  exit 1
fi
exit 0
