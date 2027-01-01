{ delib
, lib
, pkgs
, config
, ...
}:
delib.module {
  name = "krit.services.nas.smb";

  options =
    with delib;
    moduleOptions {
      enable = boolOption false;
      credentialsFile = strOption "";
    };

  nixos.ifEnabled =
    { cfg, myconfig, ... }:
    let
      nas = myconfig.krit.services.nas;
      user = myconfig.constants.user;
      group = config.users.users.${user}.group;
      shares = [
        "Amministrazione-NAS"
        "Default-volume-1"
        "Default-volume-2"
        "docker"
        "Famiglia"
        "Momentary-volume-1"
        "Momentary-volume-2"
        "personal_folder"
      ];

      commonOptions = [
        "credentials=${cfg.credentialsFile}"
        "file_mode=0777"
        "dir_mode=0777"
        "nounix"
        "forceuid"
        "forcegid"
        "uid=${user}"
        "gid=${group}"
        "noatime"
        "vers=3.1.1"
        "soft"
      ];

      mountShare =
        shareName:
        let
          localName = builtins.replaceStrings [ " " ] [ "_" ] shareName;
        in
        {
          name = "${nas.mountRoot}/smb/${user}/${localName}";
          value = {
            device = "//${nas.tailnetIp}/${shareName}";
            fsType = "cifs";
            options = commonOptions ++ [
              "fsc"
              "actimeo=60"
              "nofail"
              "_netdev"
              "noauto"
              "x-systemd.automount"
              "x-systemd.mount-timeout=15s"
            ];
          };
        };

      # UGOS exports every external disk as its own share, named after the volume
      # label: any disk share not listed in `shares` is treated as external.
      usbBase = "${nas.mountRoot}/smb/${user}/usb";

      usbSync = pkgs.writeShellApplication {
        name = "nas-smb-usb-sync";
        runtimeInputs = [
          pkgs.cifs-utils
          pkgs.coreutils
          pkgs.samba
          pkgs.util-linux
        ];
        text = ''
          base=${lib.escapeShellArg usbBase}

          # A failed listing says nothing about the disks, so change nothing.
          listing=$(timeout 30 smbclient -s /dev/null -t 10 -g \
            -A ${lib.escapeShellArg cfg.credentialsFile} \
            -L ${lib.escapeShellArg "//${nas.tailnetIp}"} 2>/dev/null) || exit 0

          declare -A wanted=() mounted=()
          listing_ok=0
          while IFS='|' read -r type name _; do
            [ "$type" = Disk ] || continue
            case "$name" in
              ${lib.concatMapStringsSep " | " lib.escapeShellArg shares})
                listing_ok=1
                continue
                ;;
              "" | . | .. | */* | *'$') continue ;;
            esac
            wanted[''${name// /_}]=$name
          done <<< "$listing"

          # Without any of the permanent shares the listing is not trustworthy.
          [ "$listing_ok" = 1 ] || exit 0

          # findmnt only reads the mount table; stat on a vanished share could block.
          while IFS= read -r target; do
            printf -v target '%b' "$target"
            case "$target" in
              "$base"/*) mounted[''${target#"$base"/}]=1 ;;
            esac
          done < <(findmnt -rn -t cifs,smb3 -o TARGET)

          mkdir -p "$base"

          for local_name in "''${!mounted[@]}"; do
            if [ -z "''${wanted[$local_name]:-}" ]; then
              echo "<5>Unmounting vanished disk $local_name"
              umount -l "$base/$local_name" && unset 'mounted[$local_name]'
            fi
          done

          for dir in "$base"/*; do
            if [ -z "''${mounted[''${dir#"$base"/}]:-}" ]; then
              rmdir "$dir" 2>/dev/null || true
            fi
          done

          for local_name in "''${!wanted[@]}"; do
            [ -z "''${mounted[$local_name]:-}" ] || continue
            dir=$base/$local_name
            mkdir -p "$dir"
            if mount.cifs ${lib.escapeShellArg "//${nas.tailnetIp}/"}"''${wanted[$local_name]}" "$dir" \
              -o ${lib.escapeShellArg (lib.concatStringsSep "," (commonOptions ++ [ "nosuid" "nodev" ]))}; then
              echo "<5>Mounted disk $local_name"
            else
              echo "<4>Mounting disk $local_name failed"
              rmdir "$dir" || true
            fi
          done
        '';
      };

      usbUnmountAll = pkgs.writeShellApplication {
        name = "nas-smb-usb-unmount";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.util-linux
        ];
        text = ''
          base=${lib.escapeShellArg usbBase}
          while IFS= read -r target; do
            printf -v target '%b' "$target"
            case "$target" in
              "$base"/*) umount -l "$target" && rmdir "$target" || true ;;
            esac
          done < <(findmnt -rn -t cifs,smb3 -o TARGET)
        '';
      };
    in
    {
      assertions = [
        {
          assertion = cfg.credentialsFile != "";
          message = "krit.services.nas.smb.credentialsFile is empty: the SMB credentials secret path is required.";
        }
      ];

      sops.secrets.nas-krit-credentials.sopsFile = ../../../common/sops/krit-common-secrets-sops.yaml;
      myconfig.krit.services.nas.smb.credentialsFile =
        lib.mkDefault config.sops.secrets.nas-krit-credentials.path;

      environment.systemPackages = [ pkgs.cifs-utils ];
      services.cachefilesd.enable = true;
      fileSystems = builtins.listToAttrs (map mountShare shares);
      myconfig.services.tailscale.enable = true;

      systemd.services.nas-smb-usb = {
        description = "Mount and unmount the external disks of the NAS";
        after = [ "tailscaled.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe usbSync;
          TimeoutStartSec = "2min";
          LogLevelMax = "notice";
        };
      };

      systemd.timers.nas-smb-usb = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "30s";
          OnUnitInactiveSec = "15s";
          AccuracySec = "1s";
        };
      };

      # Stopped when a generation or specialisation without this module is activated.
      systemd.services.nas-smb-usb-cleanup = {
        description = "Unmount the external NAS disks when the SMB module goes away";
        wantedBy = [ "multi-user.target" ];
        before = [ "nas-smb-usb.service" ];
        restartIfChanged = false;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${pkgs.coreutils}/bin/true";
          ExecStop = lib.getExe usbUnmountAll;
        };
      };

      # Lock the parent - share contents stay 0777 (NAS quirk) but only
      # the configured user can traverse to them.
      systemd.tmpfiles.rules = [
        "d ${nas.mountRoot} 0700 ${user} ${group} -"
      ];

      home-manager.users.${user}.home.file."Documents/nicol-nas".source =
        config.home-manager.users.${user}.lib.file.mkOutOfStoreSymlink
          "${nas.mountRoot}/smb/${user}";
    };
}
