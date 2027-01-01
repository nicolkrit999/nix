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
  myGitUserName = "Krit Pio Nicol";

  # 🌟 HYPRLAND APP WORKSPACES
  appWorkspaces = {
    chat = "5";
    editor = "2";
    entertainment = "6";
    fileManager = "3";
    games = "8";
    other = "10";
    terminal = "4";
    vm = "7";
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
  driftwmTerminal = myTerminal + lib.optionalString (myTerminal == "kitty")
    " -o remember_window_size=no -o initial_window_width=1000 -o initial_window_height=650";

  # driftwm startup entry: a terminal app gets its own class, so its window can be told apart
  driftwmApp =
    role: app:
    if builtins.elem app termApps then
      { command = "${driftwmTerminal} --class driftwm-startup-${role} -e ${app}"; appId = "^driftwm-startup-${role}$"; }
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
  name = "nixos-laptop";
  type = "laptop";

  homeManagerSystem = "x86_64-linux";

  myconfig =
    { myconfig, ... }:
    {
      # ---------------------------------------------------------------
      # 📦 CONSTANTS BLOCK (Data Bucket)
      # ---------------------------------------------------------------
      constants = {
        hostname = "nixos-laptop";
        mainLocale = myLocale;
        font = myFont;

        homeStateVersion = "25.11";
        emergencyAccess = false; # an initrd root shell would defeat Secure Boot (services.lanzaboote.secureBoot asserts this)

        # ---------------------------------------------------------------
        # 👤 USER IDENTITY
        # ---------------------------------------------------------------
        user = "krit";
        gitUserName = myGitUserName;
        gitUserEmail = "githubgitlabmain.hu5b7@passfwd.com";

        # ---------------------------------------------------------------
        # 🐚 SHELLS & APPS
        # ---------------------------------------------------------------
        terminal.name = myTerminal;
        shell = myShell;
        browser = myBrowser;
        editor = myEditor;
        fileManager = myFileManager;

        wallpapers = [
          {
            targetMonitor = "eDP-1";
            wallpaperURL = "https://gitea.nicolkrit.ch/krit/wallpapers-repo/raw/branch/main/various/other-user-github-repos/Maroc02/hyde-wallpapers-main/Pixel%20Dream/emerald.jpg";
            wallpaperSHA256 = "0bvdi3ckdbimibq7s6axhpgvqp2gmqnym9hakgsw2dhqrwhd7ra1";

            gifURL = "https://gitea.nicolkrit.ch/krit/wallpapers-repo/raw/branch/main/various/other-user-github-repos/Maroc02/hyde-wallpapers-main/Pixel%20Dream/may_chill.gif";
            gifSHA256 = "1v3h995fifxcdvrizr5n99h0bmja7khzi89bh33d869psrjc4ssp";
          }
          {
            targetMonitor = "*";
            wallpaperURL = "https://gitea.nicolkrit.ch/krit/wallpapers-repo/raw/branch/main/various/other-user-github-repos/Maroc02/hyde-wallpapers-main/Pixel%20Dream/emerald.jpg";
            wallpaperSHA256 = "0bvdi3ckdbimibq7s6axhpgvqp2gmqnym9hakgsw2dhqrwhd7ra1";
          }
        ];

        # ---------------------------------------------------------------
        # 🎨 THEMING
        # ---------------------------------------------------------------
        theme = {
          polarity = "dark";
          base16Theme = "gruvbox-dark";
          catppuccin = false;
          catppuccinFlavor = "mocha";
          catppuccinAccent = "sapphire";
        };

        keyboardLayout = "us,it,de,fr";
        keyboardVariant = "alt-intl,,,";

        weather = "Lugano";

        timeZone = "Europe/Zurich";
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
        gcd = "15d";
        gcn = "5";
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
        prismlauncher.enable = true;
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
        tgt.enable = false;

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
          deviceId = "02:75:78:70:6c:02";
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
              hash = "sha256-ox4JR0yDcd2HZzucyYvl670ip6B3JIENoxEXkinVcDc=";
            }
            {
              name = "gif-search";
              hash = "sha256-E7uzn4U/6tALc9Y5xM+xffFhgIKYaJ0sMFWSFT3uBBI=";
            }
            {
              name = "google-search";
              hash = "sha256-6DoPMOrxCJDMHuYu/AXnytMj8u7bzie70HE41m+hb6Q=";
            }
            {
              name = "google-translate";
              installName = "translate";
              hash = "sha256-U6m/ozKZQCAiHJuRSjXp69dHAFvTN3MTpr6lx2p2qqE=";
            }
            {
              name = "lorem-ipsum";
              hash = "sha256-Zu6Ccc5EnY8ZyCZQlEtD3dbL7CDGRNpRTi+IPlEEl+A=";
            }
            {
              name = "notion";
              hash = "sha256-amgdBoiTJmaMJu5nElFdZKfYDGraulak6PnaT+xQ6aQ=";
            }
            {
              name = "remove-paywall";
              hash = "sha256-OIi07ZdBv0ncqUbRke4iGBnF0Z8OnpXsXi/ZVoxLat0=";
            }
            {
              name = "visual-studio-code-recent-projects";
              installName = "visual-studio-code";
              hash = "sha256-uE8YOAxzvU68bWAb21s7qE0PIOiryWcIz9jOzeY2Ioc=";
            }
          ];
          extraPackages = [
            pkgs.aria2 # Required by aria2-manager extension
          ];
        };

        vikunja-desktop.enable = true;
        walker.enable = false;
        zapfast.enable = false;
        obs.enable = true; # OBS + PipeWire app-audio plugin, recordings to ~/Videos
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
          touchpadClickfingerBehavior = true;
          monitors = [
            {
              output = "eDP-1";
              mode = "3200x2000@120";
              position = "0x0";
              scale = 1.6;
              bitdepth = 10;
              supports_wide_color = 1;
              supports_hdr = 1;
            }
            {
              output = "";
              mode = "preferred";
              position = "auto";
              scale = 1;
            }
          ];
          execOnce = [
            "hyprctl dispatch 'hl.dsp.focus({ workspace = \"1\" })'"
            "[workspace 1 silent] ${myBrowser}"
            "[workspace ${appWorkspaces.editor} silent] ${smartLaunch myEditor}"
            "[workspace ${appWorkspaces.fileManager} silent] ${smartLaunch myFileManager}"
            "[workspace ${appWorkspaces.terminal} silent] ${myTerminal}"
            "sh -c 'sleep 3 && flatpak run io.github.tobagin.karere'"
          ];

          monitorWorkspaces = map
            (n: {
              workspace = toString n;
              monitor = "eDP-1";
            })
            (lib.range 1 5);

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
            ++ workspaceRules (silent appWorkspaces.vm) [ "^(winboat)$" ]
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
            ]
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
          touchpadClickfingerBehavior = true;
          enable = false;
          monitors = [
            "name:^eDP-1$,width:3200,height:2000,refresh:120,x:0,y:0,scale:1.6"
          ];
          monitorLayouts = {
            "eDP-1" = "scroller";
          };
          execOnce = [
            "sh -c 'sleep 1 && ${myBrowser}'"
            "sh -c 'sleep 5 && ${smartLaunch myEditor}'"
            "sh -c 'sleep 8 && ${smartLaunch myFileManager}'"
            "sh -c 'sleep 11 && ${myTerminal}'"
            "sh -c 'sleep 14 && flatpak run io.github.tobagin.karere'"
          ];
        };

        driftwm = {
          enable = true;
          touchpadClickfingerBehavior = true;
          outputs = [
            { name = "eDP-1"; mode = "3200x2000@120"; position = [ 0 0 ]; scale = 1.6; }
          ];
          terminalCommand = driftwmTerminal;
          extraSettings = {
            focus_follows_mouse = true;
            session.restore_windows = false;
            input.trackpad.natural_scroll = false;
            decorations.border_width = 2;
          };
          # eDP-1 is 2000x1250 logical: browser fills it, a 2x2 grid of the same width sits below (12px gaps)
          startupApps = [
            { command = myBrowser; delay = 1; x = 0; y = -24; width = 1976; height = 1178; }
            (driftwmApp "editor" myEditor // { x = -497; y = -916; width = 982; height = 582; })
            (driftwmApp "fileManager" myFileManager // { x = 497; y = -916; width = 982; height = 582; })
            {
              command = "${driftwmTerminal} --class driftwm-startup-terminal";
              appId = "^driftwm-startup-terminal$";
              x = -497;
              y = -1510;
              width = 982;
              height = 582;
            }
            {
              command = "flatpak run io.github.tobagin.karere";
              appId = "^io\\.github\\.tobagin\\.karere$";
              delay = 3;
              x = 497;
              y = -1510;
              width = 982;
              height = 582;
            }
          ];
          startupCameras = [
            { output = "eDP-1"; x = 0; y = 0; }
          ];
        };

        monitor-picker.enable = true;

        niri = {
          touchpadClickfingerBehavior = true;
          enable = false;
          outputs = {
            "eDP-1" = {
              mode = {
                width = 3200;
                height = 2000;
                refresh = 120.0;
              };
              scale = 1.6; # same scale as hyprland/mango
            };
          };
          execOnce = [
            "sh -c 'sleep 1 && ${myBrowser}'"
            "sh -c 'sleep 5 && ${smartLaunch myEditor}'"
            "sh -c 'sleep 8 && ${smartLaunch myFileManager}'"
            "sh -c 'sleep 11 && ${myTerminal}'"
            "sh -c 'sleep 14 && flatpak run io.github.tobagin.karere'"
            "sh -c 'sleep 27 && niri msg action focus-column-first'" # Refocus browser after all windows are up
          ];
        };

        # ---------------------------------------------------------------
        # 📊 WAYBARS
        # ---------------------------------------------------------------
        waybar-hyprland = {
          enable = true;
          waybarLayout = langLayout;
          cpuHotTemp = 90; # Core Ultra X7 358H limit is 100 °C
          waybarWorkspaceIcons = {
            "1" = "";
            "2" = ":";
            "3" = ":";
            "4" = ":";
            "5" = ":󰭹";
            "6" = ":";
            "7" = "";
            "8" = "";
            "9" = "";
            "10" = ":";
            "magic" = ":";
          };
        };

        waybar-mango = {
          enable = false;
          waybarLayout = langLayout;
          cpuHotTemp = 90; # Core Ultra X7 358H limit is 100 °C
        };

        waybar-driftwm = {
          enable = true;
          waybarLayout = langLayout;
          cpuHotTemp = 90;
        };

        waybar-niri = {
          enable = false;
          waybarLayout = langLayout;
          cpuHotTemp = 90; # Core Ultra X7 358H limit is 100 °C
        };

        # ---------------------------------------------------------------
        # 🖥️ DESKTOP ENVIRONMENTS
        # ---------------------------------------------------------------
        cosmic = {
          touchpadClickfingerBehavior = true;
          enable = false;
          inherit pinnedApps;
          monitors = [
            {
              output = "eDP-1";
              width = 3200;
              height = 2000;
              refresh = 120;
              scale = 1.0;
              x = 0;
              y = 0;
            }
            { output = "*"; }
          ];
          touchpadTapToClick = true;
          touchpadNaturalScroll = false;
          touchpadDisableWhileTyping = true;
          mouseNaturalScroll = false;
        };

        gnome = {
          enable = false;
          touchpadClickfingerBehavior = true; # applies when the secure-travel specialisation enables GNOME
          inherit pinnedApps;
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
          touchpads = [
            {
              name = "VEN_06CB:00 06CB:D01A Touchpad";
              vendorId = "06cb";
              productId = "d01a";
              rightClickMethod = "twoFingers";
            }
          ];
          inherit pinnedApps;
          profilePicture = "/home/${myconfig.constants.user}/.face"; # same picture as hyprlock
          monitors = [
            {
              output = "eDP-1";
              width = 3200;
              height = 2000;
              refresh = 120;
              scale = 1.50;
              x = 0;
              y = 0;
            }
            # Mirror an external display onto the panel: add
            # { output = "DP-1"; width = ...; height = ...; refresh = ...; mirror = "eDP-1"; }
            # (the source must be a declared, enabled output that does not itself mirror).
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
          configurationLimit = 5;
          consoleMode = "5"; # firmware console mode number, hardware specific
        };
        localsend.enable = true;
        shared-folder = {
          enable = true;
          users = [ myconfig.constants.user ];
        };
        resolved.enable = true;
        swaync.enable = true;
        tailscale.enable = true;
        tailscale.preferredExitNode = "at-vie-wg-001.mullvad.ts.net";

        # Power management: auto-cpufreq and tlp are mutually exclusive (asserted); thermald is independent
        auto-cpufreq.enable = true;
        tlp.enable = false;
        thermald.enable = false;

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
          avatarSize = 190;
          clockFontSize = 120;
          dateFontSize = 34;
          inputWidth = 400;
          inputHeight = 80;
          lidHoldoffSec = 2; # lid close right after resume must still suspend and lock
        };

        powerKeyLock.enable = true;

        hypridle = {
          enable = true;
          dimTimeout = 180;
          lockTimeout = 300;
          screenOffTimeout = 600;
        };

        media-idle-inhibit.enable = true;

        yubikey-auth = {
          enable = false;
          sopsFile = ../../users/krit/common/sops/krit-common-secrets-sops.yaml;
          keySecrets = [
            "u2f_key_laptop_nano"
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
          theme = "pixel-emerald";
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
            hourly = "5";
            daily = "3";
            weekly = "2";
            monthly = "1";
            yearly = "0";
          };
        };
      };

      # ---------------------------------------------------------------
      # 🎭 SHARED SPECIALIZATIONS
      # ---------------------------------------------------------------
      specializations = {
        deep-focus.enable = false;
        guest = {
          enable = true;
          scale = 1.5; # 3200x2000 panel is unusable at 1.0
        };
        ryoku.enable = false;
        safe-mode.enable = true;
        secure-travel.enable = true;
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
            steamSessionOutput = "eDP-1";
            gpu = "intel";
            xone = false;
            # Elite Series 2 over Bluetooth gets no input in Steam/Proton with xpadneo; use hid-microsoft.
            xpadneo = false;
          };
          helium.enable = false;
          kitty.enable = true;
          librewolf.enable = false;
          neovim.enable = true;
          proton-cli.enable = false;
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

          laptop = {
            camera.enable = true; # re-enabled 2026-12-13 to retest; disabled 2026-10-21 (ipu7 psys boot panic, black frames). If panic returns: set false
            flatpak.enable = true;
            local-packages.enable = true;
          };

          local-packages-common.enable = true;
          npm-common.enable = true;

          flatpak-common.enable = true;

          appimages-common.enable = true;

          logitech = {
            enable = false;
            mouses = {
              mx-master-3s.enable = true;
              mx-master-4.enable = true;
              superlight.enable = false;
            };
          };

          nas = {
            laptop-borg-backup.enable = true;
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
            partuuid = "5c3ee6b5-4d54-4ca5-9bb7-cee5b774cbf1"; # nvme0n1p3, 2T Windows C: (plain NTFS now; BitLocker needs keyFile)
            readOnly = true;
          };
        };

        # ---------------------------------------------------------------
        # 🎭 KRIT SPECIALIZATIONS
        # ---------------------------------------------------------------
        specializations = {
          entertainment.enable = false;
          home.enable = true;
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
