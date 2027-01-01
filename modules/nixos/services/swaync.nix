{ delib
, lib
, config
, pkgs
, ...
}:
delib.module {
  name = "services.swaync";
  options = with delib; moduleOptions {
    enable = boolOption true;
    customSettings = attrsOption { };
  };

  home.ifEnabled =
    { cfg
    , myconfig
    , ...
    }:
    let
      customLayout = ''
        /* Force Font Family */
        * { font-family: "${myconfig.constants.resolvedFont.propo}"; }

        /* 1. NOTIFICATION POPUP */
        .notification-row .notification-background { min-width: 30em; }

        /* 2. CONTROL CENTER (Sidebar) */
        .control-center { min-width: 24em; }

        /* 3. TEXT SIZING */
        .notification-content .summary { font-size: 1.5rem; font-weight: bold; }
        .notification-content .body { font-size: 1.1rem; }
        .notification-content .time { font-size: 0.9rem; }

        /* Remove outline */
        .notification-row { outline: none; }
      '';

      isX86 = pkgs.stdenv.hostPlatform.isx86_64;
      panels = import ../programs/waybar/panel-lib.nix { inherit pkgs; };

      caelestiaActiveOnHyprland =
        isX86
        && (myconfig.programs.caelestia.enable or false)
        && (myconfig.programs.caelestia.enableOnHyprland or false)
        && (myconfig.programs.hyprland.enable or false);

      noctaliaActiveOnHyprland =
        isX86
        && (myconfig.programs.noctalia.enable or false)
        && (myconfig.programs.noctalia.enableOnHyprland or false)
        && (myconfig.programs.hyprland.enable or false);

      noctaliaActiveOnNiri =
        isX86
        && (myconfig.programs.noctalia.enable or false)
        && (myconfig.programs.noctalia.enableOnNiri or false)
        && (myconfig.programs.niri.enable or false);

      noctaliaActiveOnMango =
        isX86
        && (myconfig.programs.noctalia.enable or false)
        && (myconfig.programs.noctalia.enableOnMango or false)
        && (myconfig.programs.mango.enable or false);

      hyprlandSwayNC =
        (myconfig.programs.hyprland.enable or false)
        && !(caelestiaActiveOnHyprland || noctaliaActiveOnHyprland);

      niriSwayNC =
        (myconfig.programs.niri.enable or false) && !noctaliaActiveOnNiri;

      mangoSwayNC =
        (myconfig.programs.mango.enable or false) && !noctaliaActiveOnMango;

      driftwmSwayNC = myconfig.programs.driftwm.enable or false;

      sessionTargets =
        (lib.optional hyprlandSwayNC "hyprland-session.target")
        ++ (lib.optional niriSwayNC "niri.service")
        ++ (lib.optional mangoSwayNC "mango-session.target")
        ++ (lib.optional driftwmSwayNC "driftwm.service");
    in


    lib.mkIf (hyprlandSwayNC || niriSwayNC || mangoSwayNC || driftwmSwayNC) {
      # waybar-panel: what the keyboard shortcut opens, so it closes the bar's other panels first.
      home.packages = myconfig.constants.resolvedFont.packages ++ [
        panels.opener
      ];
      fonts.fontconfig.enable = true;

      catppuccin.swaync.enable = false;

      services.swaync = {
        enable = true;
        package = panels.swaync;
        settings = {
          positionX = "right";
          positionY = "top";
          notification-icon-size = 64;

          layer = "overlay";
          control-center-layer = "overlay";

          timeout = 10;
          timeout-low = 5;
          timeout-critical = 0;

          notification-visibility = { } // cfg.customSettings;
        };

        style =
          if (myconfig.constants.theme.catppuccin or false) then
            lib.mkForce ''
              @import "${config.catppuccin.sources.swaync}/${
                myconfig.constants.theme.catppuccinFlavor or "mocha"
              }.css";
              ${customLayout}
            ''
          else
            lib.mkAfter ''
              ${customLayout}
            '';
      };

      systemd.user.services.swaync = {
        Unit.PartOf = lib.mkForce sessionTargets;
        Unit.After = lib.mkForce sessionTargets;
        Install.WantedBy = lib.mkForce sessionTargets;
      };
    };
}
