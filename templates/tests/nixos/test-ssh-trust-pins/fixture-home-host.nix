{ delib, ... }:
delib.host {
  name = "fx-home";
  type = "desktop";
  homeManagerSystem = "x86_64-linux";

  myconfig = _: {
    constants = {
      user = "krit";
      hostname = "fx-home";
    };
    krit.system.ssh-config.enable = true;
  };

  home = _: {
    home = {
      username = "krit";
      homeDirectory = "/home/krit";
      stateVersion = "25.11";
    };
  };
}
