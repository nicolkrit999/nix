let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  lib = flake.inputs.nixpkgs.lib;
  fx = import ../../lib/fixture-host.nix flake;

  host = fx.mkNixos [{
    myconfig.programs.hyprland.enable = lib.mkForce true;
    myconfig.programs.waybar-hyprland.enable = lib.mkForce true;
  }];
  text = (fx.hmOf host).xdg.configFile."waybar-hyprland/config".text;
  drvOf = suffix: lib.head (lib.filter (lib.hasSuffix suffix) (builtins.attrNames (builtins.getContext text)));
in
{
  popup = drvOf "-waybar-shelf.drv";
  plugin = drvOf "-waybar-shelf-module.drv";
}
