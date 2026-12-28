{ delib, config, lib, pkgs, ... }:
delib.module {
  name = "krit.programs.claude-hue";

  options = with delib; moduleOptions {
    enable = boolOption false;
    bridgeAddress = strOption "192.168.10.10";
    lightIds = listOfOption str [
      "6e6d7cdf-a5d9-49f1-933a-58120b396165"
      "f5117b39-6a69-4504-98fc-0bce2ea706c4"
    ];
  };

  nixos.ifEnabled =
    { cfg, myconfig, ... }:
    let
      user = myconfig.constants.user;
      inherit (config.users.users.${user}) home group;
    in
    lib.mkIf myconfig.programs.claude-code.enable (lib.mkMerge [
      {
        # Same exit-node bypass as krit.services.printing: the bridge is on another VLAN, so it must
        # go through the main table ahead of Tailscale's rule 5270.
        networking.networkmanager.dispatcherScripts = [{
          type = "basic";
          source = pkgs.writeShellScript "claude-hue-route-dispatch" ''
            [ "$1" = lo ] && exit 0
            case "$2" in
              up) ;;
              connectivity-change) [ "$CONNECTIVITY_STATE" = NONE ] && exit 0 ;;
              *) exit 0 ;;
            esac
            ${pkgs.iproute2}/bin/ip rule del to ${cfg.bridgeAddress}/32 lookup main priority 5100 2>/dev/null || true
            ${pkgs.iproute2}/bin/ip rule add to ${cfg.bridgeAddress}/32 lookup main priority 5100 || true
            exit 0
          '';
        }];
      }
      (lib.mkIf myconfig.krit.commonSopsSecrets.personalSecrets {
        sops.secrets.hue_app_key.sopsFile = ../../common/sops/krit-common-secrets-sops.yaml;

        sops.templates."claude-hue-config" = {
          content = ''
            BRIDGE_IP=${cfg.bridgeAddress}
            HUE_APP_KEY=${config.sops.placeholder.hue_app_key}
            LIGHT_IDS="${lib.concatStringsSep " " cfg.lightIds}"
          '';
          path = "${home}/.config/hue/config.env";
          owner = user;
          mode = "0600";
        };

        # sops-nix would create missing parents as root; the plugin needs to write logs/ here.
        system.activationScripts.claudeHueDirs = {
          deps = [ "users" "groups" ];
          text = ''
            [ -d ${home}/.config ] || install -d -o ${user} -g ${group} -m 0700 ${home}/.config
            install -d -o ${user} -g ${group} -m 0700 ${home}/.config/hue ${home}/.config/hue/logs
          '';
        };
        system.activationScripts.setupSecrets.deps = [ "claudeHueDirs" ];
      })
    ]);
}
