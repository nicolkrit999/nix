{ delib, ... }:
delib.module {
  name = "krit.services.laptop.flatpak";
  options = delib.singleEnableOption false;

  myconfig.ifEnabled.programs.flatpak = {
    enable = true;
    packages = [
      "dev.mariinkys.StarryDex" # Pokedex
    ];
  };
}
