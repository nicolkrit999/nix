# Plain NixOS bits of the portal fake host: platform, HM user base, stylix off, and what real
# hosts get from modules this fake host does not load: the xserver desktops (guest/safemode
# specialisations), HM Hyprland (hyprland-main.nix) and gnome-keyring, whose package lands in
# xdg.portal.extraPortals (common-configuration-nixos.nix). The drift check in the check
# script fails when these stop matching the real hosts.
{ inputs, lib, pkgs, ... }:
let
  case = builtins.fromJSON (builtins.getEnv "PORTAL_CASE");
  on = n: builtins.elem n case.desktops;
  ryoku = case.ryoku or false;
  common = import ../portal-common.nix { inherit lib pkgs; flake = { inherit inputs; }; };
in
{
  imports = [ inputs.stylix.nixosModules.stylix ];

  nixpkgs.hostPlatform = "x86_64-linux";
  system.stateVersion = "25.11";
  stylix.enable = false;
  documentation.enable = false;

  # The ryoku specialisation turns every myconfig desktop toggle off and gets its desktops from the
  # Ryoku module: nixpkgs Hyprland and niri, the wlr portal and its own session entries
  # (stand-ins, see portal-common.nix). withUWSM stays off like in the spec, so the nixpkgs module
  # registers its -no-uwsm session wrapper (hyprland only) over the cached stock Hyprland build.
  programs = {
    hyprland.enable = lib.mkIf ryoku true;
    niri.enable = lib.mkIf ryoku true;
  };
  xdg.portal.extraPortals = lib.mkIf ryoku [ pkgs.xdg-desktop-portal-wlr ];

  services = {
    gnome.gnome-keyring.enable = true;
    displayManager.sessionPackages = lib.optional (case.steam or false) common.steamSession ++ lib.optionals ryoku common.ryokuSessions;
    xserver = lib.mkIf (on "xfce" || on "icewm") {
      enable = true;
      desktopManager.xfce = {
        enable = on "xfce";
        # guest spec: the Wayland session pulls in programs.labwc (labwc-portals.conf, portal config)
        enableWaylandSession = case.xfceWayland or false;
      };
      windowManager.icewm.enable = on "icewm";
    };
  };

  home-manager.users.krit = {
    home = {
      username = "krit";
      homeDirectory = "/home/krit";
      stateVersion = "25.11";
    };
    manual.manpages.enable = false;
    wayland.windowManager.hyprland.enable = case.hmPortal;
  };
}
