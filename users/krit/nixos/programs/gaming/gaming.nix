{ delib, pkgs, lib, config, ... }:
delib.module {
  name = "krit.programs.gaming";

  options = delib.moduleOptions {
    enable = delib.boolOption false;
    gpu = lib.mkOption {
      type = lib.types.nullOr (lib.types.enum [ "amd" "nvidia" "intel" ]);
      default = null;
      description = "GPU vendor of the host; required when gaming is enabled, selects the vendor-specific gaming extras.";
    };
    amdLact = delib.boolOption false;
    steamSessionOutput = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "DP-2";
      description = "DRM connector the \"Steam\" (gamescope) SDDM session renders on, passed as gamescope --prefer-output. Only affects that session, not Steam started inside a normal desktop. null lets gamescope pick.";
    };
    xone = delib.boolOption true;
    xpadneo = delib.boolOption true;
    gamesSubvolume = lib.mkOption {
      type = lib.types.bool;
      default =
        (config.myconfig.services.snapshots.enable or false)
        && ((config.fileSystems."/home" or config.fileSystems."/" or { }).fsType or "") == "btrfs";
      defaultText = lib.literalMD "snapper manages /home on this host and the home filesystem is btrfs";
      description = "Keep Steam's steamapps/common in its own nested btrfs subvolume so snapper snapshots of /home do not pin deleted games. The subvolume is never deleted automatically.";
    };
  };

  nixos.ifEnabled = { cfg, myconfig, ... }:
    let
      eliteProfiles = pkgs.stdenvNoCC.mkDerivation {
        pname = "elite-profiles";
        version = "0-unstable-2026-12-25";
        src = pkgs.fetchFromGitHub {
          owner = "ChronoStriker1";
          repo = "decky-eliteforge";
          rev = "9111a8476de4c142b882a511493bfe1c149bc9d2";
          hash = "sha256-uoLERiSD7wRU1aPw/mTDoo7gYH/POH2NVc1ajvXYAJ0=";
        };
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postPatch = ''
          substituteInPlace py_modules/eliteforge/usb_linux.py \
            --replace-fail '"/usr/lib/libusb-1.0.so.0",' '"${lib.getLib pkgs.libusb1}/lib/libusb-1.0.so.0",' \
            --replace-fail 'if os.geteuid() != 0:' 'if False:'
        '';
        installPhase = ''
          runHook preInstall
          mkdir -p $out/lib/elite-profiles $out/lib/udev/rules.d
          cp -r py_modules/eliteforge $out/lib/elite-profiles/
          cp ${./elite-profiles.py} $out/lib/elite-profiles/elite-profiles.py
          install -Dm644 LICENSE $out/share/licenses/elite-profiles/LICENSE
          echo 'SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="045e", ATTR{idProduct}=="0b00", TAG+="uaccess"' \
            > $out/lib/udev/rules.d/70-elite-profiles.rules
          makeWrapper ${pkgs.python3.interpreter} $out/bin/elite-profiles \
            --add-flags "-I $out/lib/elite-profiles/elite-profiles.py"
          runHook postInstall
        '';
        meta.mainProgram = "elite-profiles";
      };
      user = myconfig.constants.user;
      userCfg = config.users.users.${user};
      script = pkgs.writeShellScript "steam-games-subvolume" ''
        export PATH=${lib.makeBinPath [ pkgs.btrfs-progs pkgs.coreutils pkgs.findutils pkgs.procps ]}
        home=${lib.escapeShellArg userCfg.home}
        user=${lib.escapeShellArg user}
        steam="$home/.local/share/Steam"
        target="$steam/steamapps/common"
        old="$target.migrating-old"
        new="$target.migrating-new"

        log() { echo "steam-games-subvolume: $*"; }

        is_subvol() { [ "$(stat -f -c %T "$1")" = btrfs ] && [ "$(stat -c %i "$1")" = 256 ]; }

        steam_running() { pgrep -x steam >/dev/null || pgrep -x steamwebhelper >/dev/null; }

        # rm works on a subvolume without user_subvol_rm_allowed; "btrfs subvolume delete" does not.
        remove() { chmod -R u+rwX "$1" 2>/dev/null; rm -rf "$1"; }

        for p in "$home" "$home/.local" "$home/.local/share" "$steam" "$steam/steamapps" "$target" "$old" "$new"; do
          if [ -L "$p" ]; then
            log "$p is a symlink, refusing to touch anything"
            exit 0
          fi
        done

        if [ ! -d "$home" ]; then
          log "home $home missing, skipping"
          exit 0
        fi
        if [ "$(stat -f -c %T "$home")" != btrfs ]; then
          log "$home is not on btrfs, skipping"
          exit 0
        fi

        if steam_running; then
          if [ -e "$old" ] || [ -e "$new" ] || { [ -d "$target" ] && ! is_subvol "$target"; }; then
            log "Steam is running, cannot migrate $target now; will retry on next run"
            exit 0
          fi
        fi

        if [ -d "$old" ]; then
          if [ ! -e "$target" ]; then
            log "restoring $old from an interrupted migration"
            mv -T "$old" "$target" || { log "cannot restore $old"; exit 0; }
          elif is_subvol "$target"; then
            # target only becomes a subvolume once it holds a complete copy
            log "removing leftover $old (migration already done)"
            remove "$old" || log "cannot fully remove $old, remove it manually"
          else
            log "both $target (plain dir) and $old exist, refusing to touch anything"
            exit 0
          fi
        fi

        if [ -e "$new" ]; then
          log "removing incomplete copy $new"
          remove "$new" || { log "cannot remove $new, remove it manually"; exit 0; }
        fi

        if [ -d "$target" ] && is_subvol "$target"; then
          exit 0
        fi

        if [ -d "$target" ]; then
          if ! foreign=$(find "$target" ! -user "$user" -print -quit) || [ -n "$foreign" ]; then
            log "$target holds files not owned by $user or unreadable ($foreign), not migrating"
            exit 0
          fi
          log "migrating existing $target into a subvolume"
          if ! btrfs subvolume create "$new"; then
            log "subvolume creation failed, $target left as it was"
            exit 0
          fi
          if ! cp -a --reflink=always "$target"/. "$new"/; then
            log "reflink copy failed, $target left as it was"
            remove "$new"
            exit 0
          fi
          if steam_running; then
            log "Steam started during the copy, will retry on next run"
            remove "$new"
            exit 0
          fi
          if ! mv -T "$target" "$old"; then
            log "cannot move $target aside, left as it was"
            remove "$new"
            exit 0
          fi
          if ! mv -T "$new" "$target"; then
            log "cannot move the new subvolume into place, restoring"
            mv -T "$old" "$target"
            exit 0
          fi
          remove "$old" || log "cannot fully remove $old, remove it manually"
          log "migration done"
          exit 0
        fi

        if ! mkdir -p "$steam/steamapps" || ! btrfs subvolume create "$target"; then
          log "cannot create $target"
          exit 0
        fi
        log "created $target"
      '';
    in
    {
      systemd.services.steam-games-subvolume = lib.mkIf cfg.gamesSubvolume {
        description = "Nested btrfs subvolume for Steam game installs";
        wantedBy = [ "multi-user.target" ];
        after = [ "local-fs.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = false;
          ExecStart = script;
          User = user;
          Group = userCfg.group;
          NoNewPrivileges = true;
        };
      };

      assertions = [
        {
          assertion = cfg.gpu != null;
          message = "krit.programs.gaming.gpu is not set: set it to \"amd\", \"nvidia\" or \"intel\" in the host file (hosts/<host>/default.nix).";
        }
        {
          assertion = !cfg.amdLact || cfg.gpu == "amd";
          message = "krit.programs.gaming.amdLact needs krit.programs.gaming.gpu = \"amd\".";
        }
        {
          assertion = cfg.gpu != "nvidia" || builtins.elem "nvidia" config.services.xserver.videoDrivers;
          message = "krit.programs.gaming.gpu = \"nvidia\" needs the host to configure the NVIDIA driver itself (services.xserver.videoDrivers = [ \"nvidia\" ] and hardware.nvidia in the host system.nix).";
        }
      ];

      myconfig.programs.prismlauncher.enable = lib.mkDefault true;

      programs = {
        steam = {
          enable = true;
          remotePlay.openFirewall = true;
          localNetworkGameTransfers.openFirewall = true;
          gamescopeSession = {
            enable = true;
            args = lib.optionals (cfg.steamSessionOutput != null) [ "--prefer-output" cfg.steamSessionOutput ];
          };
          extest.enable = true;
          extraCompatPackages = [ pkgs.proton-ge-bin ];
          protontricks = {
            enable = true;
            # Upstream has no icon and asks for "wine", which nothing here provides.
            package = pkgs.protontricks.overrideAttrs (old: {
              postFixup = (old.postFixup or "") + ''
                substituteInPlace $out/share/applications/protontricks*.desktop \
                  --replace-fail Icon=wine Icon=${pkgs.winetricks}/share/icons/hicolor/scalable/apps/winetricks.svg
              '';
            });
          };
        };
        gamemode = {
          enable = true;
          settings = {
            general.renice = 10;
            gpu.apply_gpu_optimisations = "accept-responsibility";
          };
        };
        gamescope = {
          enable = true;
          capSysNice = true;
        };
      };

      hardware = {
        graphics = {
          enable = true;
          enable32Bit = true;
          extraPackages =
            lib.optional (cfg.gpu == "intel") pkgs.intel-media-driver
            ++ lib.optional (cfg.gpu == "nvidia") pkgs.nvidia-vaapi-driver;
        };
        xone.enable = cfg.xone;
        xpadneo.enable = cfg.xpadneo;
        steam-hardware.enable = true;
        amdgpu.overdrive.enable = cfg.amdLact;
      };

      services = {
        udev.packages = [
          pkgs.game-devices-udev-rules
          eliteProfiles
          (pkgs.writeTextFile {
            destination = "/etc/udev/rules.d/70-ntsync.rules";
            name = "70-ntsync.rules";
            text = ''
              KERNEL=="ntsync", MODE="0660", TAG+="uaccess"
            '';
          })
          (pkgs.writeTextFile {
            destination = "/etc/udev/rules.d/51-disable-DS3-and-DS4-motion-controls.rules";
            name = "51-disable-DS3-and-DS4-motion-controls.rules";
            text = ''
              ACTION!="remove", SUBSYSTEM=="input", ATTRS{name}=="*Controller Motion Sensors", RUN+="${lib.getExe' pkgs.coreutils "rm"} %E{DEVNAME}", ENV{ID_INPUT_JOYSTICK}=""
            '';
          })
          (pkgs.writeTextFile {
            destination = "/etc/udev/rules.d/51-dualsense-hidraw-access.rules";
            name = "51-dualsense-hidraw-access.rules";
            text = ''
              ACTION!="remove", KERNEL=="hidraw*", ATTRS{idVendor}=="054c", ATTRS{idProduct}=="0ce6", MODE="0660", TAG+="uaccess"
              ACTION!="remove", KERNEL=="hidraw*", KERNELS=="*054C:0CE6*", MODE="0660", TAG+="uaccess"
            '';
          })
        ];
        lact.enable = cfg.amdLact;
      };

      boot = {
        kernelModules = [ "ntsync" ];
        kernel.sysctl = {
          "vm.max_map_count" = 2147483642;
          "kernel.split_lock_mitigate" = 0;
        };
      };

      environment.sessionVariables.DXVK_HDR = "1";

      environment.systemPackages = with pkgs; [
        wineWow64Packages.stagingFull
        winetricks
        lutris
        heroic
        mangohud
        goverlay
        vulkan-tools
        umu-launcher
        eliteProfiles
      ];
    };
}
