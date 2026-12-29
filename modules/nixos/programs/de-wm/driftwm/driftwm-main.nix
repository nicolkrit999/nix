{ delib
, lib
, pkgs
, config
, ...
}:
let
  int = lib.types.nullOr lib.types.int;
in
delib.module {
  name = "programs.driftwm";
  options =
    with delib;
    moduleOptions {
      execOnce = listOfOption str [ ];
      startupApps = lib.mkOption {
        type = lib.types.listOf (lib.types.submodule {
          options = {
            command = lib.mkOption { type = lib.types.str; description = "Shell command."; };
            appId = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Regex on the app_id of the window to place; null = the first new window.";
            };
            delay = lib.mkOption { type = lib.types.ints.unsigned; default = 0; description = "Seconds to wait before launching."; };
            x = lib.mkOption { type = int; default = null; description = "Canvas x of the window centre."; };
            y = lib.mkOption { type = int; default = null; description = "Canvas y of the window centre, up is positive."; };
            width = lib.mkOption { type = int; default = null; };
            height = lib.mkOption { type = int; default = null; };
          };
        });
        default = [ ];
        description = "Apps launched one after another at session start and placed on the canvas.";
      };
      startupCameras = lib.mkOption {
        type = lib.types.listOf (lib.types.submodule {
          options = {
            output = lib.mkOption { type = lib.types.str; };
            x = lib.mkOption { type = lib.types.int; };
            y = lib.mkOption { type = lib.types.int; };
          };
        });
        default = [ ];
        description = "View centre per monitor after the startup apps; the pointer ends on the last one.";
      };
      outputs = listOfOption attrs [ ];
      disabledOutputs = listOfOption str [ ];
      touchpadClickfingerBehavior = lib.mkOption { type = lib.types.nullOr lib.types.bool; default = null; description = "Touchpad clicks by finger count (two = right); false = button areas; null = libinput's device default."; };
      extraBinds = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Extra keybindings, e.g. { \"mod+y\" = \"exec chromium\"; }.";
      };
      terminalCommand = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Command of the terminal keys, with extra arguments; null = constants.terminal.name.";
      };
      extraSettings = attrsOption { };
    };

  home.ifEnabled =
    { cfg
    , parent
    , myconfig
    , ...
    }:
    let
      hasStylixPalette = (builtins.tryEval config.lib.stylix.colors.base00).success;
      c =
        if hasStylixPalette then config.lib.stylix.colors.withHashtag
        else {
          base00 = "#1e1e2e";
          base03 = "#585b70";
          base05 = "#cdd6f4";
          base0D = "#89b4fa";
        };

      screenshotsDir = myconfig.constants.screenshotsAbs;
      skwdWallActive = parent.skwdWall.enable or false;

      wp = import ../wallpaperd/mk-wallpaperd.nix { inherit lib pkgs; } {
        wm = "driftwm";
        wallpapers = myconfig.constants.wallpapers;
      };

      startup = pkgs.writeShellApplication {
        name = "driftwm-startup";
        runtimeInputs = [ pkgs.jq pkgs.coreutils ];
        # driftwm comes from the session PATH: it has to be the running build
        text = builtins.readFile ./driftwm-startup.sh;
      };
      startupConfig = pkgs.writeText "driftwm-startup.json" (builtins.toJSON {
        apps = cfg.startupApps;
        cameras = cfg.startupCameras;
      });

      # follow the caps_lock state, not the key press
      capsOsd = pkgs.writeShellApplication {
        name = "driftwm-caps-osd";
        runtimeInputs = [ pkgs.gnugrep pkgs.swayosd ];
        text = ''
          last=""
          driftwm msg --json subscribe | grep -o --line-buffered '"caps_lock":[a-z]*' | while read -r now; do
            if [[ -n $last && $now != "$last" ]]; then swayosd-client --caps-lock </dev/null || true; fi
            last=$now
          done
        '';
      };

      disableOutputs = map
        (o: "${lib.getExe pkgs.wlr-randr} --output ${lib.escapeShellArg o} --off")
        cfg.disabledOutputs;
    in
    {
      home.packages = with pkgs; [
        awww
        brightnessctl
        grim
        libnotify
        mpvpaper
        pavucontrol
        playerctl
        slurp
        swappy
        wev
        wl-clipboard
        wlopm
        wlr-randr
      ];

      # See Documentation/usage/gotchas/secret-service-single-provider.md
      services.gnome-keyring.enable = false;

      wayland.windowManager.driftwm = {
        enable = true;
        extraPortals = [ ];
        # The NixOS module already installs the session units
        systemd.enable = false;

        settings = lib.recursiveUpdate
          ({
            autostart =
              [ "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1" ]
                ++ disableOutputs
                ++ lib.optionals (!skwdWallActive) wp.launcherCmds
                ++ lib.optional (parent.swayosd.enable or true) (lib.getExe capsOsd)
                ++ cfg.execOnce
                ++ lib.optional (cfg.startupApps != [ ] || cfg.startupCameras != [ ])
                "${lib.getExe startup} ${startupConfig}";
            env = {
              NIXOS_OZONE_WL = "1";
              XDG_SCREENSHOTS_DIR = screenshotsDir;
            };
            input = {
              keyboard = {
                layout = myconfig.constants.keyboardLayout;
                variant = myconfig.constants.keyboardVariant;
                options = myconfig.constants.keyboardOptions;
              };
            } // lib.optionalAttrs (cfg.touchpadClickfingerBehavior != null) {
              trackpad = {
                click_method = if cfg.touchpadClickfingerBehavior then "clickfinger" else "button_areas";
              };
            };
            decorations = {
              bg_color = c.base00;
              fg_color = c.base05;
              border_color = c.base03;
              border_color_focused = c.base0D;
            };
            # The wallpaper supervisor draws the background
            background.type = "none";
          }
          // lib.optionalAttrs (hasStylixPalette && (config.stylix.cursor or null) != null) {
            cursor = {
              theme = config.stylix.cursor.name;
              inherit (config.stylix.cursor) size;
            };
          }
          // lib.optionalAttrs (cfg.outputs != [ ]) {
            inherit (cfg) outputs;
          })
          cfg.extraSettings;
      };
    };
}
