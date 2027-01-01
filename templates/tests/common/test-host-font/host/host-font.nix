{ delib, lib, ... }:
delib.host {
  name = "host-font";
  type = "desktop";
  homeManagerSystem = "x86_64-linux";

  home.home = {
    stateVersion = "25.11";
    username = lib.mkForce "krit";
    homeDirectory = lib.mkForce "/home/krit";
  };

  myconfig = _: {
    constants = import ../shared/constants.nix;
  };
}
