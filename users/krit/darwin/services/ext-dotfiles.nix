{ delib
, pkgs
, lib
, ...
}:

let
  mappings = {
    # general-nvim
    ".config/nvim" = "general/general-nvim/.config/nvim";
  };
in

delib.module {
  name = "darwin.services.external.dotfiles";

  options = delib.singleEnableOption false;

  home.ifEnabled = { myconfig, ... }:
    let
      homeDir = "/Users/${myconfig.constants.user}";
      mkLink = relPath:
        pkgs.runCommandLocal
          ("dotfiles-" + lib.strings.sanitizeDerivationName relPath)
          { }
          "ln -s ${lib.escapeShellArg "${homeDir}/dotfiles/${relPath}"} $out";
    in
    {
      home.file = builtins.mapAttrs (_: relPath: { source = mkLink relPath; force = true; }) mappings;
    };
}
