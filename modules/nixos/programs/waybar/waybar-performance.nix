{ delib
, lib
, ...
}:
delib.module {
  name = "programs.waybar-performance";

  # Shared by every waybar. Empty: one "System" disk, the filesystem of /nix, without temperature.
  options =
    with delib;
    moduleOptions {
      disks = listOfOption
        (submodule {
          options = {
            label = lib.mkOption { type = lib.types.str; };
            path = lib.mkOption { type = lib.types.str; }; # a mount point; the drive is found from it
            temperature = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
          };
        }) [ ];
    };
}
