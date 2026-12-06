{ delib, ... }:
delib.module {
  name = "programs.pay-respects";
  options = delib.singleEnableOption false;

  home.ifEnabled =
    { myconfig, ... }:
    let
      currentShell = myconfig.constants.shell;
    in
    {
      programs.pay-respects = {
        enable = true;
        options = [ ];
        enableBashIntegration = currentShell == "bash";
        enableZshIntegration = currentShell == "zsh";
        enableFishIntegration = currentShell == "fish";
      };
    };
}
