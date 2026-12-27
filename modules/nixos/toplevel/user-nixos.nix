{ delib, pkgs, ... }:
delib.module {
  name = "user";

  nixos.always =
    { myconfig, ... }:
    let
      currentShell = myconfig.constants.shell;

      shellPkg =
        if currentShell == "fish" then
          pkgs.fish
        else if currentShell == "zsh" then
          pkgs.zsh
        else
          pkgs.bashInteractive;
    in
    {
      programs.zsh.enable = currentShell == "zsh";
      programs.fish.enable = currentShell == "fish";
      programs.fish.useBabelfish = true;

      environment.systemPackages = [ shellPkg ];

      users = {
        defaultUserShell = shellPkg;
        users.${myconfig.constants.user} = {
          isNormalUser = true;
          shell = shellPkg;
          extraGroups = [
            "networkmanager"
            "wheel"
          ];
        };
      };
    };
}
