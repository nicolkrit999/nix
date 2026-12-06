{ delib, ... }:
delib.module {
  # Disabling this breaks fzf-prev/fzf-editor and drops fish's ctrl-g fzf-cd-widget bind
  name = "programs.fzf";
  options = delib.singleEnableOption true;

  myconfig.ifEnabled = { myconfig, ... }: {
    stylix.targets.fzf.enable = !myconfig.constants.theme.catppuccin;
  };

  home.ifEnabled =
    { myconfig
    , ...
    }:
    let
      currentShell = myconfig.constants.shell;
    in
    {
      catppuccin.fzf = {
        enable = myconfig.constants.theme.catppuccin;
        flavor = myconfig.constants.theme.catppuccinFlavor;
      };

      programs.fzf = {
        enable = true;
        enableZshIntegration = currentShell == "zsh";
        enableFishIntegration = currentShell == "fish";
        enableBashIntegration = currentShell == "bash";
      };
    };
}
