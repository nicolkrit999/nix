{ delib, inputs, lib, pkgs, ... }:
let
  # TEMP: zstd buildInput; remove when upstream lists zstd.
  openlogiUpstream = inputs.openlogi.packages.${pkgs.stdenv.hostPlatform.system}.openlogi;
  openlogiPackage =
    if lib.any (p: (p.pname or "") == "zstd") (openlogiUpstream.buildInputs or [ ]) then openlogiUpstream
    else
      openlogiUpstream.overrideAttrs (old: {
        buildInputs = (old.buildInputs or [ ]) ++ [ pkgs.zstd ];
      });
in
delib.module {
  name = "programs.openlogi";
  options = delib.singleEnableOption false;

  nixos.always = {
    disabledModules = [ "programs/openlogi.nix" ];
    imports = [ inputs.openlogi.nixosModules.default ];
  };

  nixos.ifEnabled = {
    programs.openlogi = {
      enable = true;
      package = openlogiPackage;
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
      home.activation.openlogiRemoveStaleUnit = inputs.home-manager.lib.hm.dag.entryBefore [ "reloadSystemd" ] ''
        # ${openlogiPackage}: a package update must re-run this on switch.
        for unit in "$HOME/.config/systemd/user/graphical-session.target.wants/openlogi-agent.service" \
          "$HOME/.config/systemd/user/openlogi-agent.service"; do
          case "$(${pkgs.coreutils}/bin/readlink -m "$unit")" in
            /nix/store/*-unit-openlogi-agent.service/*) run rm -f "$unit" ;;
          esac
        done
      '';
    };
}
