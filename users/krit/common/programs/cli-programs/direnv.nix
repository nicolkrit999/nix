{ delib, moduleSystem, ... }:
delib.module {
  name = "krit.programs.direnv";
  myconfig.ifEnabled.programs.nix-alias-browser.descriptionSources = [ ./direnv.nix ];
  options = delib.singleEnableOption false;

  myconfig.ifEnabled.programs.direnv.enable = true;

  home.ifEnabled =
    { myconfig, ... }:
    let
      homeDir = "${if moduleSystem == "darwin" then "/Users" else "/home"}/${myconfig.constants.user}";
      devEnvBase = "${homeDir}/${myconfig.constants.flakeDir}/templates/krit/dev-environments";
    in
    {
      home.shellAliases = {
        drva = "direnv allow ."; # Allow the current .envrc
        drvr = "direnv reload ."; # Reload the direnv environment
      };

      programs.direnv.stdlib = ''
        use_dev_env() {
          use flake ${devEnvBase}/language-specific/$1
        }
        use_combined_env() {
          use flake ${devEnvBase}/language-combined/$1
        }
      '';
    };
}
