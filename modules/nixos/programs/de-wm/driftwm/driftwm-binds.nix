{ delib
, lib
, pkgs
, ...
}:
delib.module {
  name = "programs.driftwm";

  home.ifEnabled =
    { cfg
    , parent
    , myconfig
    , ...
    }:
    let
      binds = import ../binds-lib/driftwm.nix { inherit lib; };

      screenshotsDir = myconfig.constants.screenshotsAbs;

      driftwmScreenshot = pkgs.writeShellApplication {
        name = "driftwm-screenshot";
        runtimeInputs = [ pkgs.grim pkgs.slurp pkgs.wl-clipboard pkgs.libnotify pkgs.jq pkgs.coreutils ];
        text = ''
          mkdir -p "${screenshotsDir}"
          stamp=$(date +%Y%m%d-%H%M%S)
          case ''${1:-output} in
            area)
              region=$(slurp) || exit 0
              f="${screenshotsDir}/area-$stamp.png"
              grim -g "$region" "$f"
              ;;
            *)
              out=$(driftwm msg --json state | jq -r '[.Ok.State.outputs[] | select(.active) | .name][0] // empty' || true)
              f="${screenshotsDir}/screenshot-$stamp.png"
              if [[ -n $out ]]; then grim -o "$out" "$f"; else grim "$f"; fi
              ;;
          esac
          wl-copy < "$f"
          notify-send "Screenshot" "Saved $f"
        '';
      };

      # hyprpicker 0.4.8 ignores the transform of the capture (hyprwm/hyprpicker#35)
      hyprpicker = pkgs.hyprpicker.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ./hyprpicker-output-transform.patch ];
      });

      vicinaeEnabled = parent.vicinae.enable or true;
      plainMedia = !(parent.swayosd.enable or true);

      shell = {
        launcher = if vicinaeEnabled then "vicinae toggle" else null;
        menu = if vicinaeEnabled then "vicinae toggle" else null;
        lock = "loginctl lock-session";
        emoji = if vicinaeEnabled then "vicinae vicinae://launch/core/search-emojis" else null;
        clipboard = if vicinaeEnabled then "vicinae vicinae://launch/clipboard/history" else null;
        picker = "${lib.getExe hyprpicker} -an";
        notifications = "waybar-panel toggle notifications";
        barReload = "pkill -SIGUSR2 waybar";
        barToggle = "pkill -SIGUSR1 waybar";
        screenshotScreen = "${lib.getExe driftwmScreenshot} output";
        screenshotArea = "${lib.getExe driftwmScreenshot} area";
        volumeUp = if plainMedia then "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+" else "swayosd-client --output-volume raise";
        volumeDown = if plainMedia then "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-" else "swayosd-client --output-volume lower";
        volumeMute = if plainMedia then "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle" else "swayosd-client --output-volume mute-toggle";
        micMute = "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle";
        brightnessUp = if plainMedia then "brightnessctl set 5%+" else "swayosd-client --brightness raise";
        brightnessDown = if plainMedia then "brightnessctl set 5%-" else "swayosd-client --brightness lower";
        kbdBrightnessUp = "brightnessctl --device='*::kbd_backlight' set +1";
        kbdBrightnessDown = "brightnessctl --device='*::kbd_backlight' set 1-";
        mediaPlay = if plainMedia then "playerctl play-pause" else "swayosd-client --playerctl play-pause";
        mediaNext = if plainMedia then "playerctl next" else "swayosd-client --playerctl next";
        mediaPrev = if plainMedia then "playerctl previous" else "swayosd-client --playerctl previous";
        mediaStop = if plainMedia then "playerctl stop" else "swayosd-client --playerctl stop";
      };
    in
    {
      wayland.windowManager.driftwm.settings.keybindings =
        binds { inherit (myconfig) constants; inherit (cfg) terminalCommand; inherit shell; } // cfg.extraBinds;
    };
}
