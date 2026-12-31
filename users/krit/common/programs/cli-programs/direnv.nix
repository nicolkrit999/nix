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
        # One cache folder per shell: nix-direnv deletes every other flake
        # profile in its layout dir, so two `use_*` lines in one .envrc would
        # otherwise rebuild both on every load
        _use_dev_flake() { # <flake ref> <cache name>
          local base
          base="$(direnv_layout_dir)"
          local direnv_layout_dir="$base/envs/''${2//[\/#]/-}"
          use flake "$1"
        }
        use_dev_env() {
          _use_dev_flake "${devEnvBase}/language-specific/$1" "$1"
        }
        use_combined_env() {
          _use_dev_flake "${devEnvBase}/language-combined/$1" "combined-$1"
        }
      '';
    };
}
