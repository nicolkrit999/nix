{ delib
, inputs
, ...
}:
delib.module {
  name = "programs.yazi.plugins";

  options = delib.singleEnableOption false;

  home.always = { ... }: {
    imports = [
      inputs.nix-yazi-plugins.legacyPackages.x86_64-linux.homeManagerModules.default
    ];
  };

  home.ifEnabled = _: {
    programs.yazi.enable = true;

    programs.yazi.yaziPlugins = {
      enable = true;
      plugins = {
        starship.enable = true;
        full-border.enable = true;
        git.enable = true;
        chmod = {
          enable = true;
          # plugins submenu ('u'), see yazi-keymap.nix; 'um' is unused there
          keys.mod.on = [ "u" "m" ];
        };
        jump-to-char = {
          enable = true;
          keys.toggle.on = [ "F" ];
        };
        relative-motions = {
          enable = true;
          show_numbers = "relative_absolute";
          show_motion = true;
        };
      };
    };
  };
}
