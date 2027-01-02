{ delib
, ...
}:
delib.module {
  name = "programs.cosmic";

  home.ifEnabled =
    { myconfig, ... }:
    let
      homeDir = "/home/${myconfig.constants.user}";
      builtin = variant: { __type = "enum"; inherit variant; };
      path = p: builtin "Path" // { value = [ p ]; };
    in
    {
      # Shared by the COSMIC file chooser and COSMIC Files; activation rewrites it, dropping GUI-added entries
      wayland.desktopManager.cosmic.configFile."com.system76.CosmicFiles" = {
        version = 1;
        entries.favorites =
          map builtin [ "Home" "Documents" "Downloads" "Music" "Pictures" "Videos" ]
          ++ map path [
            "${homeDir}/${myconfig.constants.flakeDir}"
            "${homeDir}/momentary"
            "/mnt"
          ];
      };
    };
}
