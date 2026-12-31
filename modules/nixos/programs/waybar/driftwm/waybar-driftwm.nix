{ delib
, lib
, config
, pkgs
, ...
}:
delib.module {
  name = "programs.waybar-driftwm";

  options =
    with delib;
    moduleOptions {
      enable = boolOption true;
      waybarLayout = attrsOption { };
      # CPU °C at which the performance icon turns red (orange 10 below)
      cpuHotTemp = intOption 90;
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

      # focused title if in this monitor's view; pinned windows are not in .windows
      titleFilter = pkgs.writeText "driftwm-window-title.jq" ''
        .[0].Ok.State as $s
        | .[1].Ok.Focused.id as $f
        | first($s.outputs[] | select(if $out == "" then .active else .name == $out end)) as $o
        | ( first($s.windows[] | select(.is_focused)
              | select(((.position[0] - $o.camera[0]) | fabs) < ($o.size[0] / $o.zoom + .size[0]) / 2
                  and ((.position[1] - $o.camera[1]) | fabs) < ($o.size[1] / $o.zoom + .size[1]) / 2))
            // first($s.pinned[]? | select(.id == $f and .output == $o.name)) )
        | .title // empty | .[0:25] | @html
      '';

      waybarConfig = w.bar // w.modules // {
        modules-left = [ "custom/window" ];
        modules-center = [ "clock" ];
        modules-right = w.modulesRight;
        "custom/performance" = w.performanceModule cfg.cpuHotTemp;
        "custom/control-center" = w.controlCenterModule "driftwm";
        "clock" = w.clockModule "driftwm";

        "custom/window" = {
          on-click = w.closePanels;
          exec = ''
            title=$({ driftwm msg --json state; driftwm msg --json focus; } 2>/dev/null \
              | ${w.jq} -rs --arg out "$WAYBAR_OUTPUT_NAME" -f ${titleFilter} 2>/dev/null)
            if [ -z "$title" ]; then
              echo "${w.userHost}"
            else
              printf '%s' "$title"
            fi
          '';
          interval = 1;
          tooltip = false;
        };
      };
    in
    w.home {
      name = "driftwm";
      title = "driftwm";
      enable = parent.driftwm.enable;
      target = "driftwm.service";
      config = waybarConfig;
      keyboard = {
        state = "driftwm msg --json layout | ${w.jq} -r '.Ok.Layout // empty'";
        next = "driftwm msg action switch-layout next";
        layouts = cfg.waybarLayout;
      };
      css = builtins.readFile ./style.css;
    };
}
