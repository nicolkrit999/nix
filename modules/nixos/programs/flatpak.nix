{ delib, inputs, lib, ... }:
let
  inherit (lib) types;
in
delib.module {
  name = "programs.flatpak";
  options = with delib; moduleOptions {
    enable = boolOption false;
    packages = listOfOption (types.either types.str types.attrs) [ ];
    remotes = listOfOption types.attrs [ ];
    overrides = lib.mkOption {
      type = types.attrsOf (types.attrsOf types.anything);
      default = { };
    };
    update.auto = {
      enable = boolOption false;
      onCalendar = strOption "weekly";
    };
  };

  nixos.always = {
    imports = [ inputs.nix-flatpak.nixosModules.nix-flatpak ];
  };

  nixos.ifEnabled = { cfg, ... }: {
    services.flatpak = {
      enable = true;
      inherit (cfg) packages overrides;
      update.auto = { inherit (cfg.update.auto) enable onCalendar; };
    } // lib.optionalAttrs (cfg.remotes != [ ]) { inherit (cfg) remotes; };
  };
}
