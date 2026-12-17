{ delib, ... }:
delib.module {
  name = "krit.services.desktop.flatpak";
  options = delib.singleEnableOption false;
  myconfig.ifEnabled.programs.flatpak = {
    enable = true;
    packages = [
    ];
  };
}
