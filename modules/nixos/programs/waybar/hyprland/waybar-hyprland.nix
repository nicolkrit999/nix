{ delib
, lib
, config
, pkgs
, ...
}:
delib.module {
  name = "programs.waybar-hyprland";

  options =
    with delib;
    moduleOptions {
      enable = boolOption true;
      waybarLayout = attrsOption { };
      # CPU °C at which the performance icon turns red (orange 10 below)
      cpuHotTemp = intOption 90;
      waybarWorkspaceIcons = attrsOption { };
      keyboardName = strOption "";
    };

  home.ifEnabled =
    { cfg
    , parent
    , myconfig
    , ...
    }:
    let
      w = (import ../contrast-lib.nix { inherit lib; }).mkWaybar {
        inherit pkgs myconfig;
        colors = config.lib.stylix.colors.withHashtag;
      };

      isHyprlandEnabled = parent.hyprland.enable;
      caelestiaActiveOnHyprland = parent.caelestia.enable && parent.caelestia.enableOnHyprland;
      noctaliaActiveOnHyprland = parent.noctalia.enable && parent.noctalia.enableOnHyprland;
      hasShellOnHyprland = caelestiaActiveOnHyprland || noctaliaActiveOnHyprland;

      waybarConfig = w.bar // w.modules // {
        modules-left = [ "hyprland/workspaces" ];
        modules-center = [ "clock" "hyprland/window" ];
        modules-right = w.modulesRight;
        "custom/performance" = w.performanceModule cfg.cpuHotTemp;
        "custom/control-center" = w.controlCenterModule "hyprland";
        "clock" = w.clockModule "hyprland";

        "hyprland/workspaces" = {
          tooltip = false;
          disable-scroll = true;
          show-special = true;
          all-outputs = false;
          format = "{id}{icon}";
          format-icons = cfg.waybarWorkspaceIcons // { default = ""; };
        };

        "hyprland/window" = {
          format = "{}";
          icon = false;
          max-length = 25;
          separate-outputs = true;
          on-click = w.closePanels;
          rewrite = {
            "^$" = w.userHost;
          };
        };
      };
    in
    w.home
      {
        name = "hyprland";
        title = "Hyprland";
        enable = isHyprlandEnabled;
        target = "hyprland-session.target";
        config = waybarConfig;
        keyboard = {
          state = "hyprctl devices -j | ${w.jq} -r --arg k '${cfg.keyboardName}' 'first(.keyboards[] | select(if $k == \"\" then .main else .name == $k end) | .active_keymap) // empty'";
          next = "hyprctl switchxkblayout ${if cfg.keyboardName != "" then cfg.keyboardName else "all"} next";
          layouts = cfg.waybarLayout;
        };
        css = w.workspacesCss + builtins.readFile ./style.css;
      } // {
      assertions = [
        {
          assertion = !(isHyprlandEnabled && hasShellOnHyprland);
          message = "waybar-hyprland is enabled together with an active shell (caelestia or noctalia) on Hyprland - disable one.";
        }
      ];
    };
}
