{ delib
, config
, lib
, pkgs
, ...
}:
delib.module {
  name = "krit.services.data-disk";
  options = with delib; moduleOptions {
    enable = boolOption false;
    # btrfs filesystem uuid; the disk carries the top-level subvolumes `games` and `files`.
    uuid = strOption "";
  };

  nixos.ifEnabled =
    { cfg, myconfig, ... }:
    let
      user = myconfig.constants.user;
      userCfg = config.users.users.${user};
      group = userCfg.group;
      games = "/mnt/data/games";
      files = "/mnt/data/files";
      prefixes = "${games}/Games/Heroic/Prefixes";
      mountUnits = [ "mnt-data-games.mount" "mnt-data-files.mount" ];
      snapshots = myconfig.services.snapshots.enable or false;
      borg = myconfig.krit.services.nas.desktop-borg-backup.enable or false;

      mount = subvol: {
        device = "/dev/disk/by-uuid/${cfg.uuid}";
        fsType = "btrfs";
        options = [ "subvol=${subvol}" "compress=zstd" "noatime" "nofail" "x-systemd.device-timeout=10s" ];
      };

      path = lib.makeBinPath [ pkgs.btrfs-progs pkgs.coreutils ];

      owner = pkgs.writeShellScript "data-disk-owner" ''
        export PATH=${path}
        chown ${lib.escapeShellArg "${user}:${group}"} ${games} ${files}
        chmod 0755 ${games}
        chmod 0700 ${files}
      '';

      layout = pkgs.writeShellScript "data-disk-layout" ''
        export PATH=${path}

        # An empty plain directory (Steam may remove and recreate its own) is replaced.
        subvol() {
          if [ -L "$1" ]; then echo "data-disk: $1 is a symlink, left alone"; return; fi
          if [ -d "$1" ]; then
            [ "$(stat -c %i "$1")" = 256 ] && return
            rmdir "$1" 2>/dev/null || { echo "data-disk: $1 is a non-empty plain directory, left alone"; return; }
          fi
          btrfs subvolume create "$1"
        }

        mkdir -p ${games}/SteamLibrary/steamapps ${games}/Games
        for d in common downloading shadercache; do
          subvol ${games}/SteamLibrary/steamapps/$d
        done
        subvol ${games}/Games/Heroic
        subvol ${prefixes}
      '';

      snapshotDirs = pkgs.writeShellScript "data-disk-snapshot-dirs" ''
        export PATH=${path}
        for p in ${games} ${files} ${prefixes}; do
          # Root must not be redirected by a symlink in the user-owned tree.
          [ "$(realpath -e "$p")" = "$p" ] || continue
          [ -e "$p/.snapshots" ] || [ -L "$p/.snapshots" ] || btrfs subvolume create "$p/.snapshots"
        done
      '';

      snapper = subvolume:
        let inherit (myconfig.services.snapshots) retention; in {
          SUBVOLUME = subvolume;
          FSTYPE = "btrfs";
          ALLOW_USERS = [ user ];
          TIMELINE_CREATE = true;
          TIMELINE_CLEANUP = true;
          TIMELINE_LIMIT_HOURLY = retention.hourly;
          TIMELINE_LIMIT_DAILY = retention.daily;
          TIMELINE_LIMIT_WEEKLY = retention.weekly;
          TIMELINE_LIMIT_MONTHLY = retention.monthly;
          TIMELINE_LIMIT_YEARLY = retention.yearly;
        };
    in
    {
      assertions = [{
        assertion = cfg.uuid != "";
        message = "krit.services.data-disk is enabled on host \"${myconfig.constants.hostname}\" but krit.services.data-disk.uuid is empty (lsblk -o NAME,UUID).";
      }];

      fileSystems.${games} = mount "games";
      fileSystems.${files} = mount "files";

      # Runs only on the mounted disk: the bare mount dirs on the root stay root-owned.
      systemd.services.data-disk-setup = {
        description = "Ownership and subvolume layout of the data disk";
        wantedBy = mountUnits;
        after = mountUnits;
        unitConfig.ConditionPathIsMountPoint = [ games files ];
        serviceConfig = {
          Type = "oneshot";
          User = user;
          Group = group;
          ExecStartPre = "+${owner}";
          ExecStart = layout;
          ExecStartPost = lib.mkIf snapshots "+${snapshotDirs}";
        };
      };

      # L without + never replaces an existing path.
      systemd.tmpfiles.rules = [ "L ${userCfg.home}/Games - ${user} ${group} - ${games}/Games" ];

      services.snapper.configs = lib.mkIf snapshots {
        games = snapper games;
        files = snapper files;
        heroic-prefixes = snapper prefixes;
      };

      services.borgmatic.configurations."desktop-data" = lib.mkIf borg {
        source_directories = [ games files ];
        # A missing disk must not fail the /home backup.
        source_directories_must_exist = false;
        exclude_patterns =
          map (d: "${games}/SteamLibrary/steamapps/${d}") [ "common" "downloading" "temp" "shadercache" "workshop" ]
          ++ map (p: "${p}/.snapshots") [ games files prefixes ]
          # borg matches re: against the path without its leading slash
          ++ [ "re:^${lib.removePrefix "/" games}/Games/Heroic/(?!Prefixes$)[^/]+$" ];
      };
    };
}
