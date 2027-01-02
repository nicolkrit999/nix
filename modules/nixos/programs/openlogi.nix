{ delib, inputs, pkgs, ... }:
delib.module {
  name = "programs.openlogi";
  options = delib.singleEnableOption false;

  nixos.always = {
    imports = [ inputs.openlogi.nixosModules.default ];
  };

  nixos.ifEnabled = {
    programs.openlogi = {
      enable = true;
      package = pkgs.openlogi;
      launchAtLogin = true;
    };
  };

  # A unit in ~/.config/systemd/user shadows the NixOS one in /etc and keeps starting
  # an old agent, which rejects the newer config.toml and runs with default settings.
  # The agent runs `systemctl --user enable` on itself, which recreates that link
  # for the current unit, so it has to be removed on every activation.
  # Only symlinks into the Nix store are removed; real hand-written files stay.
  home.ifEnabled =
    { ... }:
    {
      # Runtime pid/timestamp file, rewritten on every run.
      programs.git.ignores = [ "**/.config/openlogi/overlay.claim" ];

      home.activation.openlogiRemoveStaleUnit = inputs.home-manager.lib.hm.dag.entryBefore [ "reloadSystemd" ] ''
        # ${pkgs.openlogi}: a package update must re-run this on switch.
        for unit in "$HOME/.config/systemd/user/graphical-session.target.wants/openlogi-agent.service" \
          "$HOME/.config/systemd/user/openlogi-agent.service"; do
          case "$(${pkgs.coreutils}/bin/readlink -m "$unit")" in
            /nix/store/*-unit-openlogi-agent.service/*) run rm -f "$unit" ;;
          esac
        done
      '';
    };
}
