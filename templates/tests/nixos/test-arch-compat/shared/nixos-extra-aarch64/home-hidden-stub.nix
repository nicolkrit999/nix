{ delib, lib, ... }:
delib.module {
  name = "home";
  options = delib.moduleOptions {
    hiddenHomes = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; };
  };
}
