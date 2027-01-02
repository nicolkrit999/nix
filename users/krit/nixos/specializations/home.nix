{ delib
, lib
, pkgs
, config
, ...
}:
let
  asus = {
    make = "ASUSTek COMPUTER INC";
    model = "PG32UCDP";
    serial = "SALMQS185801";
  };
  lg = {
    make = "LG Electronics";
    model = "27GN950";
    serial = "202NTWGFH113";
  };

  description = m: "${m.make} ${m.model} ${m.serial}";
  desc = m: "desc:${description m}";

  silent = workspace: "${workspace} silent";
  workspaceRules =
    workspace: classes:
    map
      (class: {
        match.class = class;
        inherit workspace;
      })
      classes;

  gruvbox = "https://gitea.nicolkrit.ch/krit/wallpapers-repo/raw/branch/main/various/other-user-github-repos/AngelJumbo/gruvbox-wallpapers/gruvbox-wallpapers-main/wallpapers";
  kurumi = {
    wallpaperURL = "${gruvbox}/anime/Kurumi-Ebisuzawa.png";
    wallpaperSHA256 = "1rn290hx0vl70w1dvksqrp8n713zyswc0gm98zsh962nw9jrkmrk";
  };
  lookingFor = {
    wallpaperURL = "${gruvbox}/minimalistic/looking-for.png";
    wallpaperSHA256 = "0kzfnx693rj7wp9yw8pxbn9aazkvvcsd5b4ahff2qhh2sxd08v43";
  };

  # KDE and driftwm only take connector names: swap the aliases for the current ones (EDID serial)
  resolve = pkgs.writeShellApplication {
    name = "home-spec-resolve";
    runtimeInputs = [
      pkgs.gnugrep
      pkgs.gnused
    ];
    text = ''
      args=(-e "")
      for m in asus=${asus.serial} lg=${lg.serial}; do
        for d in /sys/class/drm/card*-*; do
          if grep -qaF -- "''${m#*=}" "$d/edid" 2>/dev/null; then
            n=''${d##*/}
            args+=(-e "s/\b''${m%%=*}\b/''${n#*-}/g")
            break
          fi
        done
      done
      sed "''${args[@]}"
    '';
  };

  resolvePlan = pkgs.writeShellScript "home-spec-resolve-plan" ''
    ${pkgs.coreutils}/bin/mkdir -p "$XDG_RUNTIME_DIR/home-spec/$1"
    ${lib.getExe resolve} < "$HOME/.config/$1/plan" > "$XDG_RUNTIME_DIR/home-spec/$1/plan"
  '';
  resolvedPlanService = dir: {
    Service = {
      Environment = [ "XDG_CONFIG_HOME=%t/home-spec" ];
      ExecStartPre = "${resolvePlan} ${dir}";
    };
  };

  driftwmStartup = pkgs.writeShellApplication {
    name = "driftwm-startup";
    runtimeInputs = [
      pkgs.jq
      pkgs.coreutils
    ];
    text = builtins.readFile ../../../../modules/nixos/programs/de-wm/driftwm/driftwm-startup.sh;
  };

  # Names are swapped for connectors by `resolve`
  driftwmOutputs = [
    {
      name = "asus";
      mode = "3840x2160@240";
      position = [
        1440
        560
      ];
      scale = 1.5;
    }
    {
      name = "lg";
      mode = "3840x2160@144";
      position = [
        0
        0
      ];
      scale = 1.5;
      transform = "90";
    }
  ];

  terminal = "kitty -o remember_window_size=no -o initial_window_width=1000 -o initial_window_height=650";
  app =
    command: x: y: width: height: extra:
    {
      inherit
        command
        x
        y
        width
        height
        ;
      delay = 0;
    }
    // extra;
  own = role: "^driftwm-startup-${role}$";
  driftwmSession = {
    apps = [
      (app "${terminal} --class driftwm-startup-editor -e nvim" 637 321 1262 678 {
        appId = own "editor";
        delay = 2;
      })
      (app "${terminal} --class driftwm-startup-fileManager -e yazi" 637 (-369) 1262 678 {
        appId = own "fileManager";
      })
      (app "zen-beta" (-637) (-24) 1262 1368 { })
      (app "${terminal} --class driftwm-startup-terminal" (-2200) (-856) 1416 821 {
        appId = own "terminal";
      })
      (app "${lib.getExe' pkgs.gtk3 "gtk-launch"} pwa-youtube" (-2200) (-23) 1416 821 {
        appId = "^chrome-www\\.youtube\\.com__-Default$";
      })
      (app "flatpak run io.github.tobagin.karere" (-2200) 810 1416 821 {
        appId = "^io\\.github\\.tobagin\\.karere$";
      })
    ];
    cameras = [
      {
        output = "lg";
        x = -2200;
        y = 0;
      }
      {
        output = "asus";
        x = 0;
        y = 0;
      }
    ];
  };

  driftwmLayout = pkgs.writeShellApplication {
    name = "home-spec-driftwm";
    runtimeInputs = [
      pkgs.jq
      pkgs.coreutils
      pkgs.wlr-randr
    ];
    text = ''
      while read -r out width height rate x y scale transform; do
        # wlr-randr needs the exact refresh of an advertised mode
        rate=$(wlr-randr --json | jq -r --arg o "$out" --argjson w "$width" --argjson h "$height" --argjson r "$rate" \
          '[.[] | select(.name == $o).modes[] | select(.width == $w and .height == $h).refresh] | min_by((. - $r) | fabs)')
        wlr-randr --output "$out" --mode "''${width}x''${height}@''${rate}Hz" --pos "$x,$y" --scale "$scale" --transform "$transform" || true
      done < <(${lib.getExe resolve} < ${pkgs.writeText "outputs.json" (builtins.toJSON driftwmOutputs)} \
        | jq -r '.[] | [.name] + (.mode | split("@") | (.[0] | split("x")) + [.[1]]) + .position + [.scale, .transform // "normal"] | join(" ")')
      # eDP-1 off again (races the module's own disable)
      wlr-randr --output eDP-1 --off || true

      conf=$XDG_RUNTIME_DIR/home-spec-driftwm-startup.json
      ${lib.getExe resolve} < ${pkgs.writeText "startup.json" (builtins.toJSON driftwmSession)} > "$conf"
      exec ${lib.getExe driftwmStartup} "$conf"
    '';
  };
in
delib.module {
  name = "krit.specializations.home";
  options = delib.singleEnableOption false;

  nixos.ifEnabled = {
    specialisation.home.configuration = {
      system.nixos.tags = [ "home" ];

      services.logind.settings.Login = {
        HandleLidSwitch = "ignore";
        HandleLidSwitchExternalPower = "ignore";
        HandleLidSwitchDocked = "ignore";
      };

      # The monitor-dependent values below, wallpapers excepted, mirror hosts/nixos-desktop on purpose: change both together
      myconfig = {
        # `config` is the parent system here, so eDP-1 keeps the laptop's own wallpaper
        constants.wallpapers = lib.mkForce (
          [
            (kurumi // { targetMonitor = desc asus; })
            (lookingFor // { targetMonitor = desc lg; })
            (kurumi // { targetMonitor = "*"; })
          ]
          ++ lib.filter (w: w.targetMonitor == "eDP-1") config.myconfig.constants.wallpapers
        );

        programs = {
          hyprland = {
            # eDP-1 last: GDK_SCALE comes from the first monitor
            monitors = lib.mkForce [
              {
                output = desc asus;
                mode = "3840x2160@240";
                position = "1440x560";
                scale = 1.5;
                bitdepth = 10;
              }
              {
                output = desc lg;
                mode = "3840x2160@144";
                position = "0x0";
                scale = 1.5;
                transform = 1;
                bitdepth = 10;
              }
              {
                output = "eDP-1";
                disabled = true;
              }
            ];
            monitorWorkspaces = lib.mkForce (
              map
                (n: {
                  workspace = toString n;
                  monitor = desc (if n <= 5 then asus else lg);
                })
                (lib.range 1 10)
            );
            windowRules = lib.mkForce (
              workspaceRules "2" [ "^(nvim)$" ]
              ++ workspaceRules (silent "2") [
                "^(code)$"
                "^(nvim-editor)$"
                "^(org.kde.kate)$"
                "^(jetbrains-pycharm-ce)$"
                "^(jetbrains-Clion)$"
                "^(jetbrains-idea)$"
              ]
              ++ workspaceRules (silent "3") [
                "^(org.kde.dolphin)$"
                "^(thunar)$"
                "^(yazi)$"
                "^(ranger)$"
                "^(org.gnome.Nautilus)$"
                "^(nemo)$"
              ]
              ++ workspaceRules (silent "4") [
                "^(winboat)$"
                "^(com\\.mojang\\.minecraft)$"
              ]
              ++ workspaceRules (silent "10") [ "(?i)^(actual)$" ]
              ++ workspaceRules (silent "7") [
                "^(org.jellyfin.JellyfinDesktop)$"
                "^(de\\.haeckerfelix\\.Shortwave)$"
                "^(google-chrome)$"
                "^(chrome-.*\\..*)$"
                "(?i)spotify"
                "^(sidra)$"
                "^(com\\.github\\.th-ch\\.youtube-music)$"
              ]
              ++ workspaceRules (silent "8") [
                "^(kitty)$"
                "^(alacritty)$"
                "^(foot)$"
                "^(herdr-app)$"
                "^(xfce4-terminal)$"
                "^(com.system76.CosmicTerm)$"
                "^(org.kde.konsole)$"
                "^(gnome-terminal)$"
                "^(XTerm)$"
              ]
              ++ workspaceRules (silent "9") [
                "^(discord)$"
                "^(org.telegram.desktop)$"
                "^(whatsapp-electron)$"
                "^(zapfast)$"
                "^(io\\.github\\.tobagin\\.karere)$"
              ]
              ++ workspaceRules (silent "5") [
                "^(steam)$"
                "^(steam_app_.*)$"
                "^(gamescope)$"
                "^(net\\.lutris\\.Lutris)$"
                "^(heroic)$"
                "^(org\\.prismlauncher\\.PrismLauncher)$"
                "^(goverlay)$"
                "(?i)^(io\\.github\\.ilya_zlobintsev\\.)?lact$"
              ]
              ++ workspaceRules "10" [ "(?i).*zathura.*" ]
              ++ [
                {
                  match.class = "^winboat-.*$";
                  workspace = "4";
                  suppress_event = "fullscreen maximize activate activatefocus";
                  no_initial_focus = true;
                  no_anim = true;
                  rounding = 0;
                  no_shadow = true;
                  no_blur = true;
                  opaque = true;
                }
              ]
            );
            execOnce = lib.mkForce [
              "[workspace 1 ] zen-beta"
              "[workspace 2 silent] kitty --class nvim -e nvim"
              "[workspace 3 silent] kitty --class yazi -e yazi"
              "[workspace 8 silent] kitty"
              "uwsm app -- pwa-youtube.desktop"
              "sh -c 'sleep 3 && flatpak run io.github.tobagin.karere'"
            ];
          };

          waybar-hyprland.waybarWorkspaceIcons = lib.mkForce {
            "1" = "";
            "2" = ":";
            "3" = ":";
            "4" = "";
            "5" = "";
            "6" = "";
            "7" = ":";
            "8" = ":";
            "9" = ":󰭹";
            "10" = ":";
            "magic" = ":";
          };

          niri.outputs = lib.mkForce {
            ${description asus} = {
              mode = {
                width = 3840;
                height = 2160;
                refresh = 240.0;
              };
              scale = 1.5;
              position = {
                x = 1440;
                y = 560;
              };
            };
            ${description lg} = {
              mode = {
                width = 3840;
                height = 2160;
                refresh = 144.0;
              };
              scale = 1.5;
              position = {
                x = 0;
                y = 0;
              };
              transform = {
                rotation = 90;
                flipped = false;
              };
            };
            "eDP-1".enable = false;
          };

          kde.monitors = lib.mkForce [
            {
              output = "asus";
              width = 3840;
              height = 2160;
              refresh = 240;
              scale = 1.25;
              x = 1728;
              y = 672;
            }
            {
              output = "lg";
              width = 3840;
              height = 2160;
              refresh = 144;
              scale = 1.25;
              x = 0;
              y = 0;
              transform = 90;
            }
            {
              output = "eDP-1";
              enable = false;
            }
            { output = "*"; }
          ];

          driftwm = {
            outputs = lib.mkForce (driftwmOutputs ++ [{ name = "eDP-1"; }]);
            disabledOutputs = lib.mkForce [ "eDP-1" ];
            # Run by driftwmLayout, which resolves the monitor names first
            startupApps = lib.mkForce [ ];
            startupCameras = lib.mkForce [ ];
          };
        };
      };

      home-manager.users.${config.myconfig.constants.user} = {
        wayland.windowManager.driftwm.settings.autostart = lib.mkAfter [ (lib.getExe driftwmLayout) ];
        systemd.user.services.kde-monitors = lib.mkIf config.myconfig.programs.kde.enable (
          resolvedPlanService "kde-monitors"
        );
      };
    };
  };
}
