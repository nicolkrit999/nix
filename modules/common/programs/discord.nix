{
  delib,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  branchPname = {
    stable = "discord";
    ptb = "discord-ptb";
    canary = "discord-canary";
    development = "discord-development";
  };

  nixpkgsDiscord = pkgs.discord // {
    override =
      lib.setFunctionArgs
        (
          args:
          pkgs.discord.override (
            old:
            (removeAttrs args [ "branch" ])
            // {
              pname = branchPname.${args.branch or "stable"};
              commandLineArgs = lib.concatStringsSep " " (
                lib.filter (s: s != "") [
                  (old.commandLineArgs or "")
                  (args.commandLineArgs or "")
                ]
              );
            }
          )
        )
        {
          branch = true;
          commandLineArgs = true;
          withVencord = true;
          withEquicord = true;
          withOpenASAR = true;
          vencord = true;
          equicord = true;
        };
  };
in
delib.module {
  name = "programs.discord";
  options =
    with delib;
    moduleOptions {
      enable = boolOption false;
      mod = enumOption [ "vencord" "equicord" ] "vencord";
    };

  home.always.imports = [ inputs.nixcord.homeModules.nixcord ];

  # stylix's nixcord target still reads the removed legacy option
  # programs.nixcord.discord.equicord.enable (no value in new nixcord).
  myconfig.ifEnabled.stylix.targets.nixcord.enable = false;

  home.ifEnabled = { cfg, ... }: {
    programs.nixcord = {
      enable = true;
      discord.electron.enable = true;
      discord.electron.clientMod = cfg.mod;
      discord.electron.package = lib.mkIf pkgs.stdenv.hostPlatform.isLinux nixpkgsDiscord;
    };
  };
}
