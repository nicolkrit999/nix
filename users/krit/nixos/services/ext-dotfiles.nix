{ delib
, pkgs
, lib
, ...
}:

let
  mappings = {
    # caelestia-shell
    ".config/caelestia" = "linux/linux-general/shells/quickshell/.config/caelestia";

    # general-nvim
    ".config/nvim" = "general/general-nvim/.config/nvim";

    # profile-picture
    ".face" = "linux/linux-general/profile-picture/.face";
  };
in

delib.module {
  name = "services.external.dotfiles";

  options = with delib; moduleOptions {
    enable = boolOption false;
    # false: skip the Pictures/wallpapers link into the private wallpapers repo checkout
    wallpapersLink = boolOption true;
  };

  home.ifEnabled = { cfg, myconfig, ... }:
    let
      homeDir = "/home/${myconfig.constants.user}";
      mkLink = relPath:
        pkgs.runCommandLocal
          ("dotfiles-" + lib.strings.sanitizeDerivationName relPath)
          { }
          "ln -s ${lib.escapeShellArg "${homeDir}/dotfiles/${relPath}"} $out";
      mkAbsLink = absPath:
        pkgs.runCommandLocal
          ("link-" + lib.strings.sanitizeDerivationName absPath)
          { }
          "ln -s ${lib.escapeShellArg absPath} $out";
    in
    {
      home.file = builtins.mapAttrs (_: relPath: { source = mkLink relPath; force = true; }) mappings
        // lib.optionalAttrs cfg.wallpapersLink {
        # wallpapers repo (landscape / portrait / various directly inside)
        "Pictures/wallpapers" = { source = mkAbsLink "${homeDir}/github-repos/personal/wallpapers-repo"; force = true; };
      };
    };
}
