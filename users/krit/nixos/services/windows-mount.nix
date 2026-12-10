{ delib, config, lib, pkgs, ... }:
delib.module {
  name = "krit.services.windows-mount";
  options = with delib; moduleOptions {
    enable = boolOption false;
    # No default on purpose: an unmapped host must fail the assertion, not mount nothing.
    partuuid = strOption "";
    # Legacy filesystem-uuid selector: only valid while the volume is plain NTFS.
    uuid = strOption "";
    # Path to a file holding the BitLocker passphrase or recovery password (e.g. a sops secret path).
    keyFile = strOption "";
    mapperName = strOption "windows-bitlocker";
    readOnly = boolOption false;
  };

  nixos.ifEnabled =
    { cfg, myconfig, ... }:
    let
      user = config.users.users.${myconfig.constants.user};
      device =
        if cfg.partuuid != "" then "/dev/disk/by-partuuid/${cfg.partuuid}"
        else "/dev/disk/by-uuid/${cfg.uuid}";
      link = "/run/windows-mount/device";
      mapper = "/dev/mapper/${cfg.mapperName}";
      opts = [
        # Never add 'force': a dirty ntfs3 volume must fail the mount, not be written to.
        "noatime"
        "uid=${toString user.uid}"
        "gid=${toString config.users.groups.${user.group}.gid}"
        "umask=022"
        "windows_names"
      ]
      ++ lib.optional cfg.readOnly "ro";

      prepare = pkgs.writeShellScript "windows-mount-prepare" ''
        set -u
        export PATH=${lib.makeBinPath [ pkgs.util-linux pkgs.cryptsetup pkgs.coreutils pkgs.systemd ]}
        dev=${lib.escapeShellArg device}
        name=${lib.escapeShellArg cfg.mapperName}
        key=${lib.escapeShellArg cfg.keyFile}
        fail() { echo "windows-mount: $*" >&2; exit 1; }

        udevadm settle --timeout=3 || true
        [ -b "$dev" ] || fail "device $dev not present (Windows partition missing?)"
        type=$(blkid -o value -s TYPE "$dev") || fail "cannot read filesystem type of $dev"
        mkdir -p ${builtins.dirOf link}

        case "$type" in
          ntfs)
            ln -sfn "$dev" ${link}
            ;;
          BitLocker)
            if [ ! -b ${mapper} ]; then
              [ -n "$key" ] || fail "$dev is BitLocker-encrypted but krit.services.windows-mount.keyFile is not set"
              [ -r "$key" ] || fail "BitLocker key file $key is not readable"
              tr -d '\n' < "$key" | timeout 20 cryptsetup open --type bitlk --key-file=- \
                ${lib.optionalString cfg.readOnly "--readonly"} "$dev" "$name" \
                || fail "BitLocker unlock of $dev failed (wrong key or unsupported volume)"
            fi
            ln -sfn ${mapper} ${link}
            ;;
          *)
            fail "unsupported filesystem type '$type' on $dev (expected ntfs or BitLocker)"
            ;;
        esac
      '';

      release = pkgs.writeShellScript "windows-mount-release" ''
        export PATH=${lib.makeBinPath [ pkgs.cryptsetup pkgs.coreutils ]}
        rm -f ${link}
        if [ -b ${mapper} ]; then cryptsetup close ${lib.escapeShellArg cfg.mapperName}; fi
        exit 0
      '';
    in
    {
      assertions = [
        {
          assertion = cfg.partuuid != "" || cfg.uuid != "";
          message = ''
            krit.services.windows-mount is enabled on host "${myconfig.constants.hostname}", but neither
            krit.services.windows-mount.partuuid nor .uuid is set. Set the Windows partition
            PARTUUID (lsblk -o NAME,PARTUUID,PARTLABEL) in the host config (or disable windows-mount.enable).
          '';
        }
      ];

      boot.supportedFilesystems = [ "ntfs3" ];

      systemd.services.windows-mount-prepare = {
        description = "Detect and unlock the Windows partition (ntfs or BitLocker)";
        unitConfig.PartOf = [ "mnt-windows.mount" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          TimeoutStartSec = "30s";
          ExecStart = prepare;
          ExecStop = release;
        };
      };

      systemd.mounts = [
        {
          what = link;
          where = "/mnt/windows";
          type = "ntfs3";
          options = lib.concatStringsSep "," opts;
          requires = [ "windows-mount-prepare.service" ];
          after = [ "windows-mount-prepare.service" ];
          mountConfig.TimeoutSec = "15s";
        }
      ];

      systemd.automounts = [
        {
          where = "/mnt/windows";
          wantedBy = [ "multi-user.target" ];
          automountConfig.TimeoutIdleSec = "5min";
        }
      ];
    };
}
