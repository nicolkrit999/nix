{ delib
, inputs
, pkgs
, lib
, config
, ...
}:
let
  vicinaePackage = inputs.vicinae.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
    gcc15Stdenv = pkgs.stdenv;
  };
in
delib.module {
  name = "programs.vicinae";
  options = with delib; moduleOptions {
    enable = boolOption true;
    extraExtensions = listOfOption lib.types.package [ ];
    extraRayCastExtensions = listOfOption lib.types.attrs [ ];
    extraPackages = listOfOption lib.types.package [ ];
    restartOnRebuild = boolOption true;
  };

  nixos.always = { cfg, ... }: {
    imports = [ inputs.vicinae.nixosModules.default ];
    programs.vicinae.input-server = {
      inherit (cfg) enable;
      package = vicinaePackage;
    };
  };

  nixos.ifEnabled = { cfg, myconfig, ... }:
    let
      user = myconfig.constants.user;
    in
    {
      users.groups.vicinae-input = { };
      users.users.${user}.extraGroups = [ "vicinae-input" ];
      security.wrappers.vicinae-input-server = {
        group = lib.mkForce "vicinae-input";
        permissions = "u+rx,g+x";
      };

      # Re-runs after switch when the system or HM package set changes, so new launcher entries show up.
      systemd.services.vicinae-restart-on-rebuild = lib.mkIf cfg.restartOnRebuild {
        wantedBy = [ "multi-user.target" ];
        after = [ "systemd-user-sessions.service" ];
        restartTriggers = [ config.system.path ]
          ++ lib.optional (config.home-manager.users ? ${user}) config.home-manager.users.${user}.home.path;
        path = [ pkgs.systemd pkgs.coreutils ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          uid=$(id -u ${lib.escapeShellArg user}) || exit 0
          [ -d "/run/user/$uid" ] || exit 0
          timeout 20 systemctl --user --machine=${lib.escapeShellArg user}@.host try-restart vicinae.service || true
        '';
      };
    };

  home.always = { ... }: {
    imports = [ inputs.vicinae.homeManagerModules.default ];
  };

  myconfig.ifEnabled = _: {
    stylix.targets.vicinae.fonts.enable = false;
  };

  home.ifEnabled =
    { cfg
    , myconfig
    , ...
    }:
    let
      stylixEnabled = myconfig.stylix.enable;
      mkRayCastExtension = inputs.vicinae.lib.${pkgs.stdenv.hostPlatform.system}.mkRayCastExtension;
      raycastRev = "2c6f346762a384015614a76289698c9f61ef6dd6"; # Default commit of github:raycast/extensions. Override per-extension with rev = "..." in the host.
    in
    {
      programs.vicinae = {
        enable = true;
        package = vicinaePackage;

        systemd = {
          enable = true;
          autoStart = true;
          environment = {
            USE_LAYER_SHELL = 1;
          };
        };

        settings = {
          close_on_focus_loss = false;
          consider_preedit = true;
          pop_to_root_on_close = true;
          favicon_service = "twenty";
          search_files_in_root = false;

          font = {
            normal = {
              size = 12;
              family = "JetBrainsMono Nerd Font";
            };
          };

          theme = {
            light = {
              name = if stylixEnabled then "stylix" else "vicinae-sandstone";
              icon_theme = "default";
            };
            dark = {
              name = if stylixEnabled then "stylix" else "vicinae-inkwell";
              icon_theme = "default";
            };
          };

          launcher_window = {
            opacity = lib.mkForce 0.98;
            layer_shell.layer = "overlay";
          };
        };

        extensions = (with inputs.vicinae-extensions.packages.${pkgs.stdenv.hostPlatform.system}; [
          nix
        ]) ++ cfg.extraExtensions
        ++ (map
          (ext:
            let
              installName = ext.installName or ext.name;
              base = builtins.removeAttrs ext [ "installName" ];
            in
            mkRayCastExtension ({ rev = raycastRev; } // base // {
              nativeBuildInputs = [ (pkgs.writeShellScriptBin "xdg-open" "exit 0") ];
              installPhase = ''
                runHook preInstall
                mkdir -p $out
                cp -r "$HOME/.config/raycast/extensions/${installName}/"* $out/
                runHook postInstall
              '';
            })
          )
          cfg.extraRayCastExtensions);
      };

      home.packages = cfg.extraPackages ++ [ pkgs.nerd-fonts.jetbrains-mono ];
      fonts.fontconfig.enable = true;
    };
}
