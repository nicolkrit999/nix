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
      user = myconfig.constants.user;
      userCfg = config.users.users.${user};
      script = pkgs.writeShellScript "steam-games-subvolume" ''
        export PATH=${lib.makeBinPath [ pkgs.btrfs-progs pkgs.coreutils pkgs.procps pkgs.util-linux ]}
        home=${lib.escapeShellArg userCfg.home}
        user=${lib.escapeShellArg user}
        group=${lib.escapeShellArg userCfg.group}
        steam="$home/.local/share/Steam"
        target="$steam/steamapps/common"
        old="$target.migrating-old"

        log() { echo "steam-games-subvolume: $*"; }

        is_subvol() { [ "$(stat -f -c %T "$1")" = btrfs ] && [ "$(stat -c %i "$1")" = 256 ]; }

        if [ ! -d "$home" ]; then
          log "home $home missing, skipping"
          exit 0
        fi
        if [ "$(stat -f -c %T "$home")" != btrfs ]; then
          log "$home is not on btrfs, skipping"
          exit 0
        fi

        if pgrep -x steam >/dev/null || pgrep -x steamwebhelper >/dev/null; then
          if [ -e "$old" ] || { [ -d "$target" ] && ! is_subvol "$target"; }; then
            log "Steam is running, cannot migrate $target now; will retry on next run"
            exit 0
          fi
        fi

        if [ -d "$old" ]; then
          if [ ! -e "$target" ]; then
            log "restoring $old from an interrupted migration"
            mv "$old" "$target"
          elif is_subvol "$target"; then
            log "removing leftover $old (migration already done)"
            rm -rf "$old"
          else
            log "both $target (plain dir) and $old exist, refusing to touch anything"
            exit 0
          fi
        fi

        if [ -d "$target" ] && is_subvol "$target"; then
          exit 0
        fi

        if [ -d "$target" ]; then
          log "migrating existing $target into a subvolume"
          mv "$target" "$old"
          if ! btrfs subvolume create "$target"; then
            log "subvolume creation failed, restoring"
            mv "$old" "$target"
            exit 0
          fi
          if ! cp -a --reflink=always "$old"/. "$target"/; then
            log "reflink copy failed, restoring original data"
            btrfs subvolume delete "$target"
            mv "$old" "$target"
            exit 0
          fi
          chown "$user:$group" "$target"
          rm -rf "$old"
          log "migration done"
          exit 0
        fi

        for d in "$home/.local" "$home/.local/share" "$steam" "$steam/steamapps"; do
          if [ ! -d "$d" ]; then
            mkdir "$d"
            chown "$user:$group" "$d"
          fi
        done
        btrfs subvolume create "$target"
        chown "$user:$group" "$target"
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
      ];
    };
}
