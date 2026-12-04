{ delib
, pkgs
, lib
, config
, moduleSystem
, ...
}:
delib.module {
  name = "services.tailscale";
  options = delib.moduleOptions {
    enable = delib.boolOption false;
    darwinCaskPresent = lib.mkOption {
      type = lib.types.bool;
      readOnly = true;
      internal = true;
      description = "Whether this darwin host installs the Homebrew cask \"tailscale-app\" (the alternative Tailscale provider to the nix-darwin daemon).";
    };
  };

  myconfig.always.services.tailscale.darwinCaskPresent =
    moduleSystem == "darwin"
    && builtins.elem "tailscale-app" (
      map (c: if builtins.isString c then c else c.name) config.homebrew.casks
    );

  home.ifEnabled =
    { myconfig, ... }:
    let
      currentShell = myconfig.constants.shell;

      posixHelpers = ''
        # TAILSCALE EXIT-NODE HELPERS
        # Human label for an exit node DNS name: "Germany, Frankfurt (de-fra-wg-103)".
        # Nodes without location data (non-Mullvad) fall back to their hostname.
        _tailscalenodelabel() {
          local label
          label=$(tailscale status --json | ${lib.getExe pkgs.jq} -r --arg n "$1" '.Peer[] | select(.DNSName == $n) | if .Location then "\(.Location.Country), \(.Location.City) (\(.HostName))" else .HostName end' | head -n1)
          [ -n "$label" ] || label=$1
          echo "$label"
        }

        tailscalenodeset() {
          local node
          node=$(tailscale exit-node suggest | grep -oE -m1 'exit-node=[^`[:space:]]+' | sed 's/^exit-node=//')
          if [ -z "$node" ]; then
            echo "failure, no exit node suggested" >&2
            return 1
          fi
          if tailscale set --exit-node="$node" --exit-node-allow-lan-access=true; then
            echo "success, exit node connected: $(_tailscalenodelabel "$node")"
          else
            echo "failure, could not connect to exit node $(_tailscalenodelabel "$node")" >&2
            return 1
          fi
        }

        tailscalenoderemove() {
          if tailscale set --exit-node=; then
            echo "success, exit node disconnected"
          else
            echo "failure, could not disconnect exit node" >&2
            return 1
          fi
        }
      '';

      trayscaleNeeded =
        moduleSystem == "nixos"
        && (
          myconfig.programs.hyprland.enable || myconfig.programs.niri.enable || myconfig.programs.mango.enable
        );
    in
    {
      programs = {
        zsh.initContent = lib.mkIf (currentShell == "zsh") (lib.mkAfter posixHelpers);
        bash.initExtra = lib.mkIf (currentShell == "bash") (lib.mkAfter posixHelpers);

        fish.functions = lib.mkIf (currentShell == "fish") {
          _tailscalenodelabel = ''
            set -l label (tailscale status --json | ${lib.getExe pkgs.jq} -r --arg n $argv[1] '.Peer[] | select(.DNSName == $n) | if .Location then "\(.Location.Country), \(.Location.City) (\(.HostName))" else .HostName end' | head -n1)
            test -n "$label"; or set label $argv[1]
            echo $label
          '';
          tailscalenodeset = ''
            set -l node (tailscale exit-node suggest | string match -r -g 'exit-node=([^`\s]+)')
            if test -z "$node"
              echo "failure, no exit node suggested" >&2
              return 1
            end
            if tailscale set --exit-node=$node --exit-node-allow-lan-access=true
              echo "success, exit node connected: "(_tailscalenodelabel $node)
            else
              echo "failure, could not connect to exit node "(_tailscalenodelabel $node) >&2
              return 1
            end
          '';
          tailscalenoderemove = ''
            if tailscale set --exit-node=
              echo "success, exit node disconnected"
            else
              echo "failure, could not disconnect exit node" >&2
              return 1
            end
          '';
        };
      };

      home.packages = lib.optional trayscaleNeeded pkgs.trayscale;
    };

  nixos.ifEnabled =
    { myconfig, ... }:
    {
      services.tailscale = {
        enable = true;
        openFirewall = true;
        useRoutingFeatures = "client";
        # Equivalent of running `sudo tailscale set --operator=$USER` once by
        # hand: lets the configured user run `tailscale up`/`set` without sudo.
        extraSetFlags = [ "--operator=${myconfig.constants.user}" ];
        # Only nixpkgs' tailscaled-autoconnect (present because service-wiring.nix sets
        # authKeyFile) uses these, and only in NeedsLogin/NeedsMachineAuth/Stopped. --reset is
        # needed there: `up` refuses to run unless every non-default pref is restated.
        extraUpFlags = [
          "--reset"
          "--exit-node-allow-lan-access"
          "--operator=${myconfig.constants.user}"
        ];
      };

      networking.firewall.trustedInterfaces = [ "tailscale0" ];
    };

  darwin.ifEnabled =
    let
      caskName = c: if builtins.isString c then c else c.name;
    in
    {
      services.tailscale.enable = true;

      assertions = [
        {
          assertion = !(builtins.elem "tailscale-app" (map caskName config.homebrew.casks));
          message = "myconfig.services.tailscale runs the nix-darwin tailscaled daemon, but the Homebrew cask \"tailscale-app\" is also installed. Tailscale supports only one macOS variant per machine: drop the cask or disable myconfig.services.tailscale.";
        }
      ];
    };
}
