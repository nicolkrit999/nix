{ delib
, pkgs
, lib
, inputs
, ...
}:
let
  # 🌟 CORE APPS & THEME
  myBrowser = "zen-beta";
  myTerminal = "kitty";
  myShell = "fish";
  myEditor = "nvim";
  myFileManager = "yazi";
  myLocale = "en_US.UTF-8";
  # Nerd Font by nixpkgs `nerd-fonts` attribute: "fira-code" or { main; family; propo; mono; }. null = fallback
  myFont = null;

  mangoScratch = pkgs.writeShellApplication {
    name = "mango-scratch";
    runtimeInputs = [
      pkgs.jq
      pkgs.coreutils
    ];
    text = ''
      mon=$(mmsg get all-monitors | jq -r '[.monitors[] | select(.active) | .name][0] // empty' || true)
      active=$(mmsg get all-clients | jq --arg m "$mon" '[.clients[] | select(.monitor == $m and .is_visible and (.is_global | not) and (.is_unglobal | not) and (.tags | index(0)))] | length' || echo 0)
      if (( ''${active:-0} == 0 )); then
        mmsg dispatch toggle_special_tag || true
      fi
      exec "$@"
    '';
  };

  mangoPlace = pkgs.writeShellApplication {
    name = "mango-place";
    runtimeInputs = [
      pkgs.jq
      pkgs.coreutils
    ];
    text = ''
      out=$1
      pat=$2
      shift 3
      before=$(mmsg get all-clients | jq -c '[.clients[].id]' || echo '[]')
      mmsg dispatch "focusmon,$out" || true
      "$@" &
      for _ in $(seq 60); do
        sleep 0.5
        found=$(mmsg get all-clients | jq -r --argjson b "$before" --arg p "$pat" '[.clients[] | select((.appid | test($p)) and ((.id as $i | $b | index($i)) == null))][0] | if . then "\(.id) \(.monitor)" else empty end' || true)
        if [[ -n $found ]]; then
          read -r id mon <<< "$found"
          if [[ $mon != "$out" ]]; then
            mmsg dispatch "tagmon,$out,1 client,$id"
          fi
          break
        fi
      done
    '';
  };
  myGitUserName = "Krit Pio Nicol";

  # Own profile dir: --name only takes effect on a separate (--no-remote) instance
  scratchBrowserCmd = "${myBrowser} --no-remote --profile $HOME/.local/share/scratch-browser --name scratch-browser";

  # 🌟 HYPRLAND APP WORKSPACES (Keep 1 and 6 free. Keyboard key 0 = 10)
  appWorkspaces = {
    chat = "9";
    editor = "2";
    entertainment = "7";
    fileManager = "3";
    games = "5";
    other = "10";
    terminal = "8";
    vm = "4";
  };

  silent = workspace: "${workspace} silent";
  workspaceRules =
    workspace: classes:
    map
      (class: {
        match.class = class;
        inherit workspace;
      })
      classes;

  termApps = [
    "helix"
    "hx"
    "lf"
    "nano"
    "neovim"
    "nnn"
    "nvim"
    "ranger"
    "vim"
    "yazi"
  ];
  smartLaunch =
    app: if builtins.elem app termApps then "${myTerminal} --class ${app} -e ${app}" else app;

  # kitty remembers maximize; driftwm has no per-window rule to undo it
  driftwmTerminal =
    myTerminal
    + lib.optionalString
      (
        myTerminal == "kitty"
      ) " -o remember_window_size=no -o initial_window_width=1000 -o initial_window_height=650";

  # driftwm startup entry: a terminal app gets its own class, so its window can be told apart
  driftwmApp =
    role: app:
    if builtins.elem app termApps then
      {
        command = "${driftwmTerminal} --class driftwm-startup-${role} -e ${app}";
        appId = "^driftwm-startup-${role}$";
      }
    else
      { command = app; };

  # 🌟 DESKTOP MAP & RESOLVE FUNCTION
  desktopMap = {
    "firefox" = "firefox.desktop";
    "librewolf" = "librewolf.desktop";
    "google-chrome" = "google-chrome.desktop";
    "nvim" = "custom-nvim.desktop";
    "code" = "code.desktop";
    "kate" = "org.kde.kate.desktop";
    "yazi" = "yazi.desktop";
    "ranger" = "ranger.desktop";
    "dolphin" = "org.kde.dolphin.desktop";
    "thunar" = "thunar.desktop";
    "nautilus" = "org.gnome.Nautilus.desktop";
    "nemo" = "nemo.desktop";
  };
  resolve = name: desktopMap.${name} or "${name}.desktop";

  langLayout = {
    "format-en" = "🇺🇸-EN";
    "format-it" = "🇮🇹-IT";
    "format-de" = "🇩🇪-DE";
    "format-fr" = "🇫🇷-FR";
  };

  pinnedApps = [
    (resolve myBrowser)
    (resolve myEditor)
    (resolve myFileManager)
    "github-desktop.desktop"
    "LocalSend.desktop"
    "proton-pass.desktop"
    "actual.desktop"
    "io.github.tobagin.karere.desktop"
    "com.anthropic.Claude.desktop"
    "vikunja-desktop.desktop"
  ];
in

delib.host {
  name = "nixos-desktop";
  type = "desktop";

  homeManagerSystem = "x86_64-linux";

  myconfig =
    { myconfig, ... }:
    {
      constants = {
        hostname = "nixos-desktop";
        mainLocale = myLocale;
        font = myFont;

        homeStateVersion = "25.11";

        emergencyAccess = false;

        user = "krit";
        gitUserName = myGitUserName;
        gitUserEmail = "githubgitlabmain.hu5b7@passfwd.com";

        shell = myShell;
        browser = myBrowser;
        editor = myEditor;
        fileManager = myFileManager;

        wallpapers = [
          {
            targetMonitor = "DP-1";

            wallpaperURL = "https://gitea.nicolkrit.ch/krit/wallpapers-repo/raw/branch/main/various/other-user-github-repos/fr0st-xyz/wallz/wallz-main/Nordic%20Blue/02.%20Nordic%20Blue.jpg";
            wallpaperSHA256 = "0w7699lvxsvflxzb0xzml3cph6fgnl8pn707822jrdsh8h8lnpxa";

            videoURL = "https://gitea.nicolkrit.ch/krit/wallpapers-repo/raw/branch/main/various/various-videos-gifs/landscape/girl-desk-working.MP4";
            videoSHA256 = "0q6asqgcq0n5va8210v5jhqlqw7nzw1i5wdr8cn8bccj316fnfgy";
          }
          {
            targetMonitor = "DP-2";

            wallpaperURL = "https://gitea.nicolkrit.ch/krit/wallpapers-repo/raw/branch/main/various/other-user-github-repos/fr0st-xyz/wallz/wallz-main/Nordic%20Blue/03.%20Nordic%20Blue.jpg";
            wallpaperSHA256 = "1p55hqqmwrvr8xbsxk2z3brb5x3y7ywsckyvlcl431i7w37j15c3";

            videoURL = "https://gitea.nicolkrit.ch/krit/wallpapers-repo/raw/branch/main/various/various-videos-gifs/portrait/purple-car.mp4";
            videoSHA256 = "0g1gxwhwbg7brglwxg069ivacs33p7hmy4mn7gkz9zh4xlwrmag4";
          }
          {
            targetMonitor = "*";

            wallpaperURL = "https://gitea.nicolkrit.ch/krit/wallpapers-repo/raw/branch/main/various/other-user-github-repos/fr0st-xyz/wallz/wallz-main/Nordic%20Blue/01.%20Nordic%20Blue.jpg";
            wallpaperSHA256 = "0q4simvbyvjwrzh1nv0skxygz5rdr2gfrbhmbiixj3q04k8dqfxh";
          }
        ];

        theme = {
          polarity = "dark";
          base16Theme = "catppuccin-mocha";
          catppuccin = false;
          catppuccinFlavor = "mocha";
          catppuccinAccent = "sapphire";
        };

        keyboardLayout = "us,it,de,fr";
        keyboardVariant = "alt-intl,,,";

        weather = "Lugano";

        timeZone = "Europe/Zurich";

        terminal.name = myTerminal;
      };

      # ---------------------------------------------------------------
      # 🌐 TOP-LEVEL MODULES
      # ---------------------------------------------------------------
      attic = {
        enable = true;
        push = true;
        serverUrl = "http://${myconfig.krit.services.nas.host}:8081";
        cacheName = "krit-nix";
        publicKey = "krit-nix:whY2oqegMU3c1dowH39O7Z7I3aAfwMpB/WZNy0/wykk=";
        authTokenPath = "/run/secrets/attic-push-token";
      };

      bluetooth = {
        enable = true;
        autoEnableOnBoot = true;
        publicAddress = "00:41:0E:2C:53:0D"; # adapter MAC under NixOS (real/Windows one is ...53:0C); not the headphones (WH-1000XM4 = F8:4E:17:BF:E5:CE)
      };

      cachix = {
        enable = true;
        push = true;
        authTokenPath = "/run/secrets/cachix-push-token";
      };

      home-packages.enable = true;
      mime = {
        enable = true;
        videoPlayer = "vlc"; # mp4 mkv webm avi mov
        audioPlayer = "vlc"; # mp3 flac ogg wav m4a
        docEditor = "ai.storyteller.wordcraft"; # docx doc odt rtf
        sheetEditor = "ai.storyteller.gridcraft"; # xlsx xls ods csv
        slideEditor = "ai.storyteller.deckcraft"; # pptx ppt odp
        mailClient = "flectar-mail"; # mailto: links, eml
        extraAppPackages = [ ]; # package names for role overrides, e.g. docEditor = "org.kde.kate.desktop" + [ "kate" ]
      };

      nh = {
        enable = true;
        gcd = "30d";
        gcn = "3";
      };
      nix-sweeps.enable = false;
      qt.enable = true;

      stylix = {
        enable = true;
        targets = { };
      };

      zram = {
        enable = true;
        zramPercent = 25;
      };

      # ---------------------------------------------------------------
      # 🚀 PROGRAMS
      # ---------------------------------------------------------------
      programs = {
        atuin.enable = false;
        bat.enable = true;
        yazi.plugins.enable = true;
        cava.enable = false;
        # mcpSecrets / mcpEnv default in users/krit/common/programs/claude-code/claude-code-personal.nix
        claude-code.enable = true;
        claude-desktop.enable = true;
        codex.enable = false;
        comma.enable = true;
        concord.enable = true;
        direnv.enable = true;
        doom.enable = false;
        eza.enable = true;
        fastfetch.enable = true;
        fzf = {
          enable = true;
          nix-search-tv.enable = false;
        };

        git = {
          enable = true;
          customGitIgnores = [ ];
        };

        google-antigravity.enable = false;
        headroom.enable = false;
        agent-reach = {
          enable = true;
          browserChannels = true;
        };
        herdr.enable = true;
        kitty.fontSize = 12;
        lazygit.enable = true;
        nix-alien.enable = false;
        nix-ld.enable = false;
        nltchNur = {
          enable = false;
          packages = [ ];
        };

        npm = {
          enable = true;
          hostPackages = [ ]; # host-specific npm packages go here; shared ones live in npm-common
        };
        openlogi.enable = true;
        pay-respects.enable = true;
        shell-aliases.enable = true;
        shell-env.javaHome = true;
        sidra.enable = true;
        skwdWall.enable = false;
        spotifyAdblock.enable = true;
        starship.enable = true;
        statix.enable = false;
        swayosd.enable = true;
        television.enable = false;
        tgt.enable = true;

        thunderbird = {
          enable = false;
          sopsFile = ../../users/krit/common/sops/krit-common-secrets-sops.yaml;
          accounts = [
            {
              name = "gmail";
              addressLocalSecretName = "thunderbird_gmail_address_local";
              addressDomainSecretName = "thunderbird_gmail_address_domain";
              realName = myGitUserName;
              flavor = "gmail.com";
              primary = true;
              authentication = "login";
              passwordSecretName = "thunderbird_gmail_app_password";
            }
            {
              name = "outlook";
              addressLocalSecretName = "thunderbird_outlook_address_local";
              addressDomainSecretName = "thunderbird_outlook_address_domain";
              realName = myGitUserName;
              flavor = "outlook.office365.com";
            }
          ];
        };

        tmux.enable = true;
        iosDevice.enable = true;
        usbMirror.enable = true;
        uxplay = {
          enable = true;
          deviceId = "02:75:78:70:6c:01";
        };

        appimages = {
          enable = true;
          # Host-specific AppImages go here (shared ones live in appimages-common)
          apps = [ ];
        };

        vicinae = {
          enable = true;
          extraExtensions = with inputs.vicinae-extensions.packages.${pkgs.stdenv.hostPlatform.system}; [
            agenda
            aria2-manager
            case-converter
            color-converter
            fuzzy-files
            github
            it-tools
            nerdfont-search
            niri
            number-converter
            podman
            port-killer
            process-manager
            ssh
            wifi-commander
            wikipedia
            zoxide-recent-directories
          ];
          extraRayCastExtensions = [
            {
              name = "downloads-manager";
              hash = "sha256-RCZDk4UfUEpyLn6c27pPClmKPWCwf1dPjJjGLuEEY+o=";
            }
            {
              name = "gif-search";
              hash = "sha256-E7uzn4U/6tALc9Y5xM+xffFhgIKYaJ0sMFWSFT3uBBI=";
            }
            {
              name = "google-search";
              hash = "sha256-e1QbZOZMRxtzDEMyC3EPo0wQU8na2ivWt3N3DhkA+r0=";
            }
            {
              name = "google-translate";
              installName = "translate";
              hash = "sha256-uOIDskNh5jauZXMNiu4YZGskAQxFzi8CRuMldZBIH6M=";
            }
            {
              name = "lorem-ipsum";
              hash = "sha256-Zu6Ccc5EnY8ZyCZQlEtD3dbL7CDGRNpRTi+IPlEEl+A=";
            }
            {
              name = "notion";
              hash = "sha256-mBOFTrfOeyT2MmBAwhflSosBEFjj2AOz4Y4MJ2j2g00=";
            }
            {
              name = "remove-paywall";
              hash = "sha256-OIi07ZdBv0ncqUbRke4iGBnF0Z8OnpXsXi/ZVoxLat0=";
            }
            {
              name = "visual-studio-code-recent-projects";
              installName = "visual-studio-code";
              hash = "sha256-e6kXAcPuazlhYLpCkmBoqF1A9jnR3/IzZ9bXUKjExrs=";
            }
          ];
          extraPackages = [
            pkgs.aria2 # Required by aria2-manager extension
          ];
        };

        obs.enable = true; # OBS + PipeWire app-audio plugin, recordings to ~/Videos
        vikunja-desktop.enable = true;
        walker.enable = false;
        zapfast.enable = false;
        zathura = {
          enable = true;
          defaultMode = "light";
        };
        zoxide.enable = true;
        nix-alias-browser.enable = true;

        # ---------------------------------------------------------------
        # 🐚 SHELLS
        # ---------------------------------------------------------------
        caelestia = {
          enable = false;
          enableOnHyprland = true;
        };

        noctalia = {
          enable = false;
          enableOnHyprland = false;
          enableOnNiri = true;
          enableOnMango = false;
        };

        # ---------------------------------------------------------------
        # 🪟 WINDOW MANAGERS
        # ---------------------------------------------------------------
        hyprland = {
          enable = true;
          terminalOpacity = 0.9;
          monitors = [
            {
              output = "DP-1";
              mode = "3840x2160@240";
              position = "1440x560";
              scale = 1.5;
              bitdepth = 10;
            }
            {
              output = "DP-2";
              mode = "3840x2160@144";
              position = "0x0";
              scale = 1.5;
              transform = 1;
              bitdepth = 10;
            }
            {
              output = "HDMI-A-1";
              mode = "1920x1080@60";
              position = "0x0";
              scale = 1;
              mirror = "DP-1";
            }
          ];
          execOnce = [
            myBrowser
            "[workspace ${appWorkspaces.editor} silent] ${smartLaunch myEditor}"
            "[workspace ${appWorkspaces.fileManager} silent] ${smartLaunch myFileManager}"
            "[workspace ${appWorkspaces.terminal} silent] ${myTerminal}"
            "uwsm app -- pwa-youtube.desktop"
            "sh -c 'sleep 3 && flatpak run io.github.tobagin.karere'"
          ];
          monitorWorkspaces = map
            (n: {
              workspace = toString n;
              monitor = if n <= 5 then "DP-1" else "DP-2";
            })
            (lib.range 1 10);

          windowRules =
            workspaceRules appWorkspaces.editor [ "^(${myEditor})$" ]
            ++ workspaceRules (silent appWorkspaces.editor) [
              "^(code)$"
              "^(nvim-editor)$"
              "^(org.kde.kate)$"
              "^(jetbrains-pycharm-ce)$"
              "^(jetbrains-Clion)$"
              "^(jetbrains-idea)$"
            ]
            ++ workspaceRules (silent appWorkspaces.fileManager) [
              "^(org.kde.dolphin)$"
              "^(thunar)$"
              "^(${myFileManager})$"
              "^(ranger)$"
              "^(org.gnome.Nautilus)$"
              "^(nemo)$"
            ]
            ++ workspaceRules (silent appWorkspaces.vm) [
              "^(winboat)$"
              "^(com\\.mojang\\.minecraft)$"
            ]
            ++ workspaceRules (silent appWorkspaces.other) [ "(?i)^(actual)$" ]
            ++ workspaceRules (silent appWorkspaces.entertainment) [
              "^(org.jellyfin.JellyfinDesktop)$"
              "^(de\\.haeckerfelix\\.Shortwave)$"
              "^(google-chrome)$"
              "^(chrome-.*\\..*)$"
              "(?i)spotify"
              "^(sidra)$"
              "^(com\\.github\\.th-ch\\.youtube-music)$"
            ]
            ++ workspaceRules (silent appWorkspaces.terminal) [
              "^(${myTerminal})$"
              "^(alacritty)$"
              "^(foot)$"
              "^(herdr-app)$"
              "^(xfce4-terminal)$"
              "^(com.system76.CosmicTerm)$"
              "^(org.kde.konsole)$"
              "^(gnome-terminal)$"
              "^(XTerm)$"
            ]
            ++ workspaceRules (silent appWorkspaces.chat) [
              "^(discord)$"
              "^(org.telegram.desktop)$"
              "^(whatsapp-electron)$"
              "^(zapfast)$"
              "^(io\\.github\\.tobagin\\.karere)$"
            ]
            ++ workspaceRules (silent appWorkspaces.games) [
              "^(steam)$"
              "^(steam_app_.*)$"
              "^(gamescope)$"
              "^(net\\.lutris\\.Lutris)$"
              "^(heroic)$"
              "^(org\\.prismlauncher\\.PrismLauncher)$"
              "^(goverlay)$"
              "(?i)^(io\\.github\\.ilya_zlobintsev\\.)?lact$"
            ]
            ++ workspaceRules appWorkspaces.other [ "(?i).*zathura.*" ]
            ++ [
              {
                match.class = "^winboat-.*$";
                workspace = appWorkspaces.vm;
                suppress_event = "fullscreen maximize activate activatefocus";
                no_initial_focus = true;
                no_anim = true;
                rounding = 0;
                no_shadow = true;
                no_blur = true;
                opaque = true;
              }
            ];
        };

        mango = {
          enable = false;
          monitors = [
            "name:^DP-1$,width:3840,height:2160,refresh:240,x:1440,y:560,scale:1.5"
            "name:^DP-2$,width:3840,height:2160,refresh:144,x:0,y:0,scale:1.5,rr:1"
            "name:^HDMI-A-1$,width:1920,height:1080,refresh:60,x:4000,y:560,scale:1,disable:1"
          ];
          monitorLayouts = {
            "DP-1" = "center_tile";
            "DP-2" = "vertical_deck";
            "HDMI-A-1" = "scroller";
          };
          execOnce = [
            # DP-1
            "sh -c 'sleep 3 && ${myTerminal} --class mango-startup-fileManager -e ${myFileManager}'"
            "sh -c 'sleep 6 && ${myTerminal} --class mango-startup-editor -e ${myEditor}'"
            "sh -c 'sleep 9 && exec ${lib.getExe mangoPlace} DP-1 ^${myBrowser}$ -- ${myBrowser}'"

            # DP-2
            "sh -c 'sleep 12 && ${myTerminal} --class mango-startup-terminal'"
            "sh -c 'sleep 15 && ${lib.getExe' pkgs.gtk3 "gtk-launch"} pwa-youtube'"
            "sh -c 'sleep 18 && flatpak run io.github.tobagin.karere'"
          ];
          windowRules = [
            "monitor:^DP-1$,app_id:^mango-startup-fileManager$"
            "monitor:^DP-1$,app_id:^mango-startup-editor$"
            "monitor:^DP-2$,app_id:^chrome-www\\.youtube\\.com__-Default$"
            "monitor:^DP-2$,app_id:^mango-startup-terminal$"
            "monitor:^DP-2$,app_id:^zapfast$"
            "monitor:^DP-2$,app_id:^io\\.github\\.tobagin\\.karere$"
            "is_floating:1,width:0.8,height:0.8,tags:0,app_id:^scratch-term$"
            "is_floating:1,width:0.8,height:0.8,tags:0,app_id:^scratch-fs$"
            "is_floating:1,width:0.8,height:0.8,tags:0,app_id:^scratch-browser$"
          ];
          extraBinds = [
            "SUPER+SHIFT,Return,spawn,${lib.getExe mangoScratch} ${myTerminal} --class scratch-term"
            "SUPER+SHIFT,F,spawn,${lib.getExe mangoScratch} ${myTerminal} --class scratch-fs -e ${myFileManager}"
            "SUPER+SHIFT,B,spawn,sh -c 'exec ${lib.getExe mangoScratch} ${scratchBrowserCmd}'"
          ];
        };

        driftwm = {
          enable = false;
          outputs = [
            {
              name = "DP-1";
              mode = "3840x2160@240";
              position = [
                1440
                560
              ];
              scale = 1.5;
            }
            {
              name = "DP-2";
              mode = "3840x2160@144";
              position = [
                0
                0
              ];
              scale = 1.5;
              transform = "90";
            }
            {
              name = "HDMI-A-1";
              mode = "1920x1080@60";
              position = [
                4000
                560
              ];
              scale = 1.0;
            }
            { name = "DP-3"; }
          ];
          # JetKVM and the sensor panel (driftwm ignores non-desktop)
          disabledOutputs = [
            "HDMI-A-1"
            "DP-3"
          ];
          terminalCommand = driftwmTerminal;
          extraSettings = {
            focus_follows_mouse = true;
            session.restore_windows = false;
            input.trackpad.natural_scroll = false;
            decorations.border_width = 2;
          };
          # Canvas areas, y up: DP-1 (2560x1440) around 0/0, DP-2 (1440x2560, portrait) around -2200/0
          startupApps = [
            (
              driftwmApp "editor" myEditor
              // {
                delay = 2;
                x = 637;
                y = 321;
                width = 1262;
                height = 678;
              }
            )
            (
              driftwmApp "fileManager" myFileManager
              // {
                x = 637;
                y = -369;
                width = 1262;
                height = 678;
              }
            )
            {
              command = myBrowser;
              x = -637;
              y = -24;
              width = 1262;
              height = 1368;
            }
            {
              command = "${driftwmTerminal} --class driftwm-startup-terminal";
              appId = "^driftwm-startup-terminal$";
              x = -2200;
              y = -856;
              width = 1416;
              height = 821;
            }
            {
              command = "${lib.getExe' pkgs.gtk3 "gtk-launch"} pwa-youtube";
              appId = "^chrome-www\\.youtube\\.com__-Default$";
              x = -2200;
              y = -23;
              width = 1416;
              height = 821;
            }
            {
              command = "flatpak run io.github.tobagin.karere";
              appId = "^io\\.github\\.tobagin\\.karere$";
              x = -2200;
              y = 810;
              width = 1416;
              height = 821;
            }
          ];
          startupCameras = [
            {
              output = "DP-2";
              x = -2200;
              y = 0;
            }
            {
              output = "DP-1";
              x = 0;
              y = 0;
            }
          ];
        };

        monitor-picker.enable = false;

        niri = {
          enable = false;
          outputs = {
            "DP-1" = {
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
            "DP-2" = {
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
            # I-17: niri cannot mirror; HDMI-A-1 is the JetKVM (hyprland mirrors it, mango disables it), so disable it
            "HDMI-A-1" = {
              enable = false;
            };
          };
          execOnce = [
            "sh -c 'sleep 1 && ${myBrowser}'"
            "sh -c 'sleep 5 && ${smartLaunch myEditor}'"
            "sh -c 'sleep 8 && ${smartLaunch myFileManager}'"
            "sh -c 'sleep 11 && ${myTerminal}'"
            "sh -c 'sleep 14 && flatpak run io.github.tobagin.karere'" # Sleep necessary to allow loading right polarity
            "sh -c 'sleep 30 && niri msg action focus-column-first'" # Refocus browser after all windows are up
          ];
        };

        # ---------------------------------------------------------------
        # 📊 WAYBARS
        # ---------------------------------------------------------------
        waybar-hyprland = {
          enable = true;
          waybarLayout = langLayout;
          keyboardName = "mode-designs-m256w-h";
          waybarWorkspaceIcons = {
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
        };

        waybar-mango = {
          enable = false;
          waybarLayout = langLayout;
        };

        waybar-performance.disks = [
          {
            label = "System";
            path = "/nix";
            temperature = true;
          } # Lexar NM790
          {
            label = "Games";
            path = "/mnt/data/games";
            temperature = true;
          } # Corsair MP600 CORE XT
        ];

        waybar-driftwm = {
          enable = false;
          waybarLayout = langLayout;
        };

        waybar-niri = {
          enable = false;
          waybarLayout = langLayout;
        };

        # ---------------------------------------------------------------
        # 🖥️ DESKTOP ENVIRONMENTS
        # ---------------------------------------------------------------
        cosmic = {
          enable = false;
          inherit pinnedApps;
          monitors = [
            {
              output = "DP-1";
              width = 3840;
              height = 2160;
              refresh = 240;
              scale = 1.5;
              x = 1440;
              y = 560;
            }
            {
              output = "DP-2";
              width = 3840;
              height = 2160;
              refresh = 144;
              scale = 1.5;
              x = 0;
              y = 0;
              transform = 90;
            }
            {
              output = "HDMI-A-1";
              enable = false;
            }
            { output = "*"; }
          ];
          touchpadTapToClick = true;
          touchpadNaturalScroll = false;
          touchpadDisableWhileTyping = true;
          mouseNaturalScroll = false;
          dockAutohide = "Always";
        };

        gnome = {
          enable = false;
          inherit pinnedApps;
          monitors = [
            {
              output = "DP-1";
              vendor = "AUS";
              product = "PG32UCDP";
              serial = "SALMQS185801";
              width = 3840;
              height = 2160;
              refresh = 240.016;
              x = 2160;
              y = 560;
              primary = true;
            }
            {
              output = "DP-2";
              vendor = "GSM";
              product = "27GN950";
              serial = "202NTWGFH113";
              width = 3840;
              height = 2160;
              refresh = 143.999;
              x = 0;
              y = 0;
              transform = 90;
            }
            {
              # JetKVM: kept off (a mirror would force DP-1 down to 1080p)
              output = "HDMI-1";
              vendor = "DWE";
              product = "HDMI";
              serial = "0";
              enable = false;
            }
            { output = "*"; }
          ];
          wmKeybindings = {
            switch-to-workspace-left = [
              "<Super>Page_Up"
              "<Super>KP_Prior"
              "<Super><Alt>Left"
              "<Control><Alt>Left"
            ];
            switch-to-workspace-right = [
              "<Super>Page_Down"
              "<Super>KP_Next"
              "<Super><Alt>Right"
              "<Control><Alt>Right"
            ];
            maximize = [
              "<Super>Up"
            ];
            minimize = [
              "<Super>h"
            ];
            toggle-maximized = [
              "<Super>m"
              "<Alt>F10"
            ];
          };
        };

        kde = {
          enable = true;
          inherit pinnedApps;
          profilePicture = "/home/${myconfig.constants.user}/.face"; # same picture as hyprlock
          monitors = [
            {
              output = "DP-1";
              width = 3840;
              height = 2160;
              refresh = 240;
              scale = 1.25;
              x = 1728; # right of DP-2 (2160 px / 1.25 scale)
              y = 672; # vertically centred on DP-2 ((3072 - 1728) / 2)
            }
            {
              output = "DP-2";
              width = 3840;
              height = 2160;
              refresh = 144;
              scale = 1.25;
              x = 0;
              y = 0;
              transform = 90;
            }
            {
              # JetKVM: mirrors DP-1 (it is disabled on the other WMs)
              output = "HDMI-A-1";
              width = 1920;
              height = 1080;
              refresh = 60;
              mirror = "DP-1";
            }
            { output = "*"; }
          ];
        };
      };

      # ---------------------------------------------------------------
      # ⚙️ SERVICES
      # ---------------------------------------------------------------
      services = {
        audio.enable = true;
        autotrash.enable = true;
        external = {
          dotfiles.enable = true;
          dotfiles-private.enable = true;
        };
        impermanence.enable = true;
        lanzaboote = {
          enable = true;
          secureBoot = true; # Documentation/usage/secure-boot/lanzaboote.md
          configurationLimit = 3; # kernels and initrds of every generation live on the ESP
          consoleMode = "keep";
        };
        localsend.enable = true;
        openrgb = {
          enable = true;
          startupProfile = "default"; # created and saved in the OpenRGB GUI
        };
        shared-folder = {
          enable = true;
          users = [ myconfig.constants.user ];
        };
        resolved.enable = true;
        sensor-panel = {
          enable = true;
          connector = "DP-3";
          mainConnectors = [
            "DP-1"
            "DP-2"
          ];
          cpuTempSensor = "k10temp/Tctl";
          cpuTempLimit = 89; # Ryzen 9 7950X3D Tjmax
          cpuLiquidSensor = "nct6687/SMBus 1"; # CPU loop
          gpuPciAddress = "0000:03:00.0";
          gpuLiquidSensor = "nct6687/SMBus 0"; # GPU loop
        };
        swaync.enable = true;
        tailscale.enable = true;
        tailscale.preferredExitNode = "at-vie-wg-001.mullvad.ts.net";

        locale = {
          enable = true;
          address = "it_CH.UTF-8";
          identification = "it_CH.UTF-8";
          measurement = "it_CH.UTF-8";
          monetary = "it_CH.UTF-8";
          name = "it_CH.UTF-8";
          numeric = "it_CH.UTF-8";
          paper = "it_CH.UTF-8";
          telephone = "it_CH.UTF-8";
          # 12h AM/PM, day-month-year, English names, Sunday week start; bare name on purpose (see the option docs)
          time = "en_IN";
        };

        hyprlock = {
          use24HourClock = false; # 12h lock clock
          avatarSize = 220;
          clockFontSize = 138;
          dateFontSize = 39;
          inputWidth = 460;
          inputHeight = 92;
        };

        hypridle = {
          enable = true;
          dimTimeout = 900;
          lockTimeout = 1800;
          screenOffTimeout = 3600;
        };

        media-idle-inhibit.enable = true;

        yubikey-auth = {
          enable = false;
          sopsFile = ../../users/krit/common/sops/krit-common-secrets-sops.yaml;
          keySecrets = [
            "u2f_key_desktop_sknfc"
            "u2f_key_keychain_5ci"
          ];
        };

        sddm-astronaut = {
          enable = false;
          embeddedTheme = "hyprland_kath";
          use24HourClock = false; # 12h greeter clock
        };
        sddm-qylock = {
          enable = true;
          theme = "pixel-munchlax";
          use24HourClock = false; # 12h greeter clock
        };
        sddm-pixie = {
          enable = false;
          use24HourClock = false;
          background = "koi-fish.png";
          avatar = "face-512.jpg";
        };

        snapshots = {
          enable = true;
          retention = {
            hourly = "24";
            daily = "7";
            weekly = "4";
            monthly = "3";
            yearly = "2";
          };
        };
      };

      # ---------------------------------------------------------------
      # 🎭 SHARED SPECIALIZATIONS
      # ---------------------------------------------------------------
      specializations = {
        deep-focus.enable = false;
        guest.enable = true;
        ryoku = {
          enable = false;
          # The desktop never suspends (builds, JetKVM, background jobs), like its hypridle.
          settings.power.idle.battery.suspendSec = 0;
          settings.power.idle.ac.suspendSec = 0;
        };
        safe-mode.enable = true;
        secure-travel.enable = false;
      };

      # ---------------------------------------------------------------
      # 👤 KRIT
      # ---------------------------------------------------------------
      krit = {
        commonSopsSecrets.enable = true;

        programs = {
          alacritty.enable = false;
          chromium.enable = false;
          claude-code-personal.enable = true;
          claude-hue.enable = true;
          claude-code-wrappers.enable = true;
          direnv.enable = true;
          discord.enable = true;
          dolphin.enable = true;
          firefox.enable = false;
          gaming = {
            enable = true;
            steamSessionOutput = "DP-1";
            gpu = "amd";
            amdLact = true;
            # Elite Series 2 over Bluetooth gets no input in Steam/Proton with xpadneo; use hid-microsoft.
            xpadneo = false;
          };
          helium.enable = false;
          kitty.enable = true;
          librewolf.enable = false;
          neovim.enable = true;
          proton-cli.enable = true;
          pwas.enable = true;
          ranger.enable = false;
          shell-aliases.enable = true;
          yazi.enable = true;
          zen-browser.enable = true;
        };

        services = {
          cloud = {
            googleDrive.enable = true;
            onedrivePersonal.enable = false;
            pcloud.enable = false;
            protonDrive.enable = true;
          };

          desktop = {
            flatpak.enable = true;
            local-packages.enable = true;
          };

          local-packages-common.enable = true;
          npm-common.enable = true;

          flatpak-common.enable = true;

          appimages-common.enable = true;

          logitech.enable = false;

          nas = {
            desktop-borg-backup.enable = true;
            opencloud-mount.enable = true;
            smb.enable = true;
            sshfs.enable = false;
          };

          network-tools.enable = true;

          printing = {
            enable = true;
            defaultPrinter = "hp_nicol_stampante";
            printers = [
              {
                name = "hp_nicol_stampante";
                description = "HP OfficeJet Pro 8120e";
                address = "192.168.10.21";
                scanner = true;
                ppdOptions = {
                  media = "iso_a4_210x297mm";
                  sides = "two-sided-long-edge";
                };
              }
              {
                name = "EPSON_SC-P600";
                description = "EPSON SC-P600";
                address = "192.168.10.20";
                ppdOptions.media = "iso_a4_210x297mm";
              }
            ];
          };

          windows-mount = {
            enable = true;
            partuuid = "82697293-fc85-4fa4-9924-4f21eecc8b28";
          };

          data-disk = {
            enable = true;
            uuid = "f5172b10-48dc-45fe-8b24-52932a04763e";
          };
        };

        # ---------------------------------------------------------------
        # 🎭 KRIT SPECIALIZATIONS
        # ---------------------------------------------------------------
        specializations = {
          entertainment.enable = true;
          school.enable = true;
        };

        # ---------------------------------------------------------------
        # 🔧 KRIT SYSTEM
        # ---------------------------------------------------------------
        system = {
          default-user.enable = true;
          git-ssh-signing.enable = true;
          ssh-config = {
            enable = true;
            gatewayAlias = true;
          };
          virtualisation.enable = true;
        };

        # ---------------------------------------------------------------
        # 🏠 KRIT HOME
        # ---------------------------------------------------------------
        home.base.enable = true;
      };
    };
}
