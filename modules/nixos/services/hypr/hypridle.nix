{ delib
, pkgs
, lib
, ...
}:
delib.module {
  name = "services.hypridle";

  options = with delib; moduleOptions {
    enable = boolOption true;
    dimTimeout = intOption 300;
    lockTimeout = intOption 330;
    screenOffTimeout = intOption 360;
  };

  home.ifEnabled =
    { cfg
    , myconfig
    , ...
    }:
    let
      noctalia = myconfig.programs.noctalia or { };
      caelestia = myconfig.programs.caelestia or { };
      noctaliaOn = wm: (noctalia."enableOn${wm}" or false) && (myconfig.programs.${lib.toLower wm}.enable or false);
      noctaliaActive =
        pkgs.stdenv.hostPlatform.isx86_64
        && (noctalia.enable or false)
        && (noctaliaOn "Hyprland" || noctaliaOn "Niri" || noctaliaOn "Mango");

      caelestiaActive =
        pkgs.stdenv.hostPlatform.isx86_64
        && (caelestia.enable or false)
        && (caelestia.enableOnHyprland or false)
        && (myconfig.programs.hyprland.enable or false);

      universalLock = pkgs.writeShellScriptBin "universal-lock" (lib.optionalString noctaliaActive ''
        if ${lib.getExe pkgs.noctalia} msg session lock > /dev/null 2>&1; then
           exit 0
        fi
      '' + lib.optionalString caelestiaActive ''
        if pgrep -f caelestia-shell > /dev/null && caelestiaqs ipc call lock lock > /dev/null 2>&1; then
           exit 0
        fi
      '' + ''
        if command -v hyprlock > /dev/null; then
           pidof hyprlock || hyprlock
           exit 0
        fi
      '');

      wmEnabled = wm: myconfig.programs.${wm}.enable or false;
      isWmEnabled = wmEnabled "hyprland" || wmEnabled "niri" || wmEnabled "mango" || wmEnabled "driftwm";
      wmTargets =
        lib.optional (wmEnabled "hyprland") "hyprland-session.target"
        ++ lib.optional (wmEnabled "niri") "niri.service"
        ++ lib.optional (wmEnabled "mango") "mango-session.target"
        ++ lib.optional (wmEnabled "driftwm") "driftwm.service";

      # A script file, so pgrep -f cannot match the pattern in a parent `sh -c` command line.
      nixBusy = pkgs.writeShellScript "nix-busy" ''
        pgrep -f 'nix.build|nix.flake.check|nh.os|nixos-rebuild' > /dev/null
      '';
      busyGuard = "${nixBusy} && exit 0";

      # `dim` never saves an already dimmed level; `restore` only acts on a dimmed screen and falls back to 100%.
      backlightDim = pkgs.writeShellApplication {
        name = "backlight-dim";
        runtimeInputs = [ pkgs.brightnessctl pkgs.coreutils ];
        text = ''
          state="''${XDG_RUNTIME_DIR:-/tmp}/backlight-dim"
          while IFS=, read -r dev _ cur _ max; do
            low=$((max / 50 > 0 ? max / 50 : 1))
            case ''${1:-} in
              dim)
                ((cur > low)) || continue
                mkdir -p "$state"
                echo "$cur" > "$state/$dev"
                brightnessctl -q -c backlight -d "$dev" set "$low"
                ;;
              restore)
                if ((cur <= low)); then
                  old=$(cat "$state/$dev" 2>/dev/null || true)
                  brightnessctl -q -c backlight -d "$dev" set "''${old:-100%}"
                fi
                rm -f "$state/$dev"
                ;;
              *)
                exit 2
                ;;
            esac
          done < <(brightnessctl -c backlight -lm 2>/dev/null)
        '';
      };

      wlopmDpms = name: pkgs.writeShellApplication {
        inherit name;
        runtimeInputs = [ pkgs.wlopm pkgs.gawk pkgs.coreutils ];
        text = ''
          rec="''${XDG_RUNTIME_DIR:-/tmp}/${name}-''${WAYLAND_DISPLAY:-wayland-0}"
          case ''${1:-} in
            off)
              { cat "$rec" 2>/dev/null || true; wlopm | awk '$2 == "on" { print $1 }'; } | sort -u > "$rec.new"
              mv "$rec.new" "$rec"
              while read -r o; do wlopm --off "$o"; done < "$rec"
              ;;
            on)
              if [[ -s $rec ]]; then
                while read -r o; do wlopm --on "$o"; done < "$rec"
              fi
              rm -f "$rec"
              ;;
            *)
              exit 2
              ;;
          esac
        '';
      };

      mangoDpms = wlopmDpms "mango-dpms";
      driftwmDpms = wlopmDpms "driftwm-dpms";

      dpms = state: "if pgrep -x '[.]?Hyprland(-wrapp)?' > /dev/null; then hyprctl dispatch 'hl.dsp.dpms({ action = \"${state}\" })'; elif pgrep -x niri > /dev/null; then niri msg action power-${state}-monitors; elif pgrep -x mango > /dev/null; then ${lib.getExe mangoDpms} ${state}; "
        + lib.optionalString (wmEnabled "driftwm") "elif pgrep -x driftwm > /dev/null; then ${lib.getExe driftwmDpms} ${state}; "
        + "fi";
      dpmsOff = dpms "off";
      dpmsOn = dpms "on";
    in
    lib.mkIf isWmEnabled {
      home.packages = [ universalLock ];

      systemd.user.services.hypridle = {
        Unit.PartOf = lib.mkForce wmTargets;
        Unit.After = lib.mkForce wmTargets;
        Install.WantedBy = lib.mkForce wmTargets;
        # hypridle drops a pending on-resume when it stops.
        Service.ExecStopPost = "${lib.getExe backlightDim} restore";
      };

      services.hypridle = {
        enable = true;
        # Backport of hyprwm/hypridle#215 (lost on-resume after an idle inhibitor ends); drop with hypridle > 0.1.8.
        package = pkgs.hypridle.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [
            (pkgs.fetchpatch {
              url = "https://github.com/hyprwm/hypridle/commit/3b6ad31af62185a3565e39f55969b4fa73853ead.patch";
              hash = "sha256-rRklX2dkRctKoqMFIf5PYq6/wL+nBopHpOaVPbM/BL8=";
            })
          ];
        });

        settings = {
          general = {
            # The unused "hyprlock" argument is needed: hypridle's inhibit_sleep "auto" only delays suspend
            # until the session is locked if lock_cmd contains that literal (0.1.8, src/core/Hypridle.cpp).
            # Without it the PC suspends before the lock is up and Hyprland shows its lockdead screen on wake.
            lock_cmd = "${universalLock}/bin/universal-lock hyprlock";
            before_sleep_cmd = "loginctl lock-session";
            after_sleep_cmd = dpmsOn;
          };

          listener = [
            {
              timeout = cfg.dimTimeout;
              on-timeout = "${busyGuard}; ${lib.getExe backlightDim} dim";
              on-resume = "${lib.getExe backlightDim} restore";
            }
            {
              timeout = cfg.lockTimeout;
              on-timeout = "${busyGuard}; loginctl lock-session";
            }
            {
              timeout = cfg.screenOffTimeout;
              on-timeout = "${busyGuard}; ${dpmsOff}";
              on-resume = dpmsOn;
            }
          ];
        };
      };
    };
}
