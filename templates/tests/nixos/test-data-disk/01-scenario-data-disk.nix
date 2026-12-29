let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  inherit (flake.inputs.nixpkgs) lib;
  fx = import ../../lib/fixture-host.nix flake;

  check = cond: detail: if cond then "ok" else "FAIL: ${detail}";
  twin = modules: (fx.mkNixos modules).config;

  uuid = "00000000-0000-0000-0000-000000000001";
  otherUuid = "00000000-0000-0000-0000-000000000002";
  disk = args: { myconfig.krit.services.data-disk = { enable = true; inherit uuid; } // args; };
  snapshots = { myconfig.services.snapshots.enable = true; };
  borg = { myconfig.krit.services.nas.desktop-borg-backup.enable = true; };

  on = twin [ (disk { }) ];
  other = twin [ (disk { uuid = otherUuid; }) ];
  empty = twin [ (disk { uuid = ""; }) ];
  off = twin [ (disk { enable = false; }) ];
  offEmpty = twin [ (disk { enable = false; uuid = ""; }) ];
  snap = twin [ (disk { }) snapshots ];
  snapOnly = twin [ snapshots ];
  backup = twin [ (disk { }) borg ];
  borgOnly = twin [ borg ];

  games = "/mnt/data/games";
  files = "/mnt/data/files";
  dirs = [ games files ];
  mountUnits = [ "mnt-data-games.mount" "mnt-data-files.mount" ];
  diskSnapper = [ "files" "games" "heroic-prefixes" ];

  underData = lib.hasPrefix "/mnt/data";
  mountsOf = c: lib.filter underData (lib.attrNames c.fileSystems);
  failing = c: lib.filter (a: !a.assertion && lib.hasInfix "krit.services.data-disk" a.message) c.assertions;

  words = r: lib.filter (w: builtins.isString w && w != "") (builtins.split "[[:space:]]+" r);
  rulePath = r: lib.elemAt (words r) 1;
  createsUnderData = rules: lib.filter (r: underData (rulePath r)) rules;
  scriptsNamingData = c: lib.attrNames (lib.filterAttrs
    (_: s: lib.hasInfix "/mnt/data" (if builtins.isString s then s else s.text))
    c.system.activationScripts);

  setup = on.systemd.services.data-disk-setup;
  user = on.myconfig.constants.user;
  home = on.users.users.${user}.home;
  group = on.users.users.${user}.group;
  linkRules = lib.filter (lib.hasInfix "/mnt/data") on.systemd.tmpfiles.rules;

  snapperNames = c: lib.filter (n: lib.elem n diskSnapper) (lib.attrNames c.services.snapper.configs);
  diskSubvolumes = c: lib.filter underData (map (s: s.SUBVOLUME) (lib.attrValues c.services.snapper.configs));
  post = c: toString (c.systemd.services.data-disk-setup.serviceConfig.ExecStartPost or "");

  data = c: c.services.borgmatic.configurations."desktop-data";
  sorted = lib.sort (a: b: a < b);
in
{
  excludes = (data backup).exclude_patterns;

  checks = {
    check-empty-uuid-asserts = check (lib.length (failing empty) == 1 && lib.hasInfix "uuid is empty" (lib.head (failing empty)).message)
      "enable=true uuid=\"\" must raise the uuid assertion once, got ${toString (lib.length (failing empty))}";
    check-set-uuid-and-disabled-empty-uuid-pass = check (failing on == [ ] && failing offEmpty == [ ])
      "data-disk assertion fires with a uuid set, or with the module disabled";

    check-both-mounts-share-the-uuid-device = check
      (sorted (mountsOf on) == sorted dirs
        && lib.all (d: on.fileSystems.${d}.device == "/dev/disk/by-uuid/${uuid}") dirs
        && lib.all (d: other.fileSystems.${d}.device == "/dev/disk/by-uuid/${otherUuid}") dirs)
      "mounts ${toString (mountsOf on)} with devices ${toString (map (d: on.fileSystems.${d}.device or "none") dirs)} must both be /dev/disk/by-uuid/<uuid>";
    check-mounts-are-distinct-btrfs-subvolumes = check
      (lib.elem "subvol=games" on.fileSystems.${games}.options
        && lib.elem "subvol=files" on.fileSystems.${files}.options
        && lib.all (d: on.fileSystems.${d}.fsType == "btrfs") dirs)
      "expected btrfs with subvol=games and subvol=files";
    check-mounts-are-nofail = check (lib.all (d: lib.elem "nofail" on.fileSystems.${d}.options) dirs)
      "a mount lacks nofail, a missing disk would break the boot";

    check-setup-service-gated-on-both-mountpoints = check
      (sorted (lib.toList setup.unitConfig.ConditionPathIsMountPoint) == sorted dirs
        && sorted setup.wantedBy == sorted mountUnits
        && lib.all (u: lib.elem u setup.after) mountUnits)
      "data-disk-setup must run only after and because of both mounts, with ConditionPathIsMountPoint on both";
    check-no-tmpfiles-or-activation-on-mount-dirs = check
      (createsUnderData on.systemd.tmpfiles.rules == [ ] && scriptsNamingData on == [ ])
      "created on the root when the disk is absent: tmpfiles ${toString (createsUnderData on.systemd.tmpfiles.rules)}, activation ${toString (scriptsNamingData on)}";
    check-home-games-link-never-replaces = check
      (map words linkRules == [ [ "L" "${home}/Games" "-" user group "-" "${games}/Games" ] ])
      "expected one plain L rule ${home}/Games -> ${games}/Games, got ${builtins.toJSON linkRules}";
    check-control-tmpfiles-probe-sees-mount-dirs = check
      (createsUnderData [ "d ${games} 0755 u g - -" "L /home/u/Games - u g - ${games}" ] == [ "d ${games} 0755 u g - -" ])
      "the tmpfiles probe does not flag a planted rule on a mount dir";

    check-snapper-configs-with-snapshots = check
      (snapperNames snap == diskSnapper
        && sorted (diskSubvolumes snap) == sorted (dirs ++ [ "${games}/Games/Heroic/Prefixes" ])
        && post snap != "")
      "snapshots on: snapper ${toString (snapperNames snap)} on ${toString (diskSubvolumes snap)}, ExecStartPost '${post snap}'";
    check-no-snapper-without-snapshots = check (diskSubvolumes on == [ ] && post on == "")
      "snapshots off: snapper subvolumes ${toString (diskSubvolumes on)}, ExecStartPost '${post on}'";
    check-no-snapper-without-data-disk = check (snapOnly.services.snapper.configs != { } && diskSubvolumes snapOnly == [ ])
      "snapshots on without data-disk must keep its own configs and add none under /mnt/data";

    check-borg-sources-include-both-mounts = check
      (lib.all (d: lib.elem d (data backup).source_directories) dirs && lib.elem "/persist" (data backup).source_directories)
      "source_directories is ${toString (data backup).source_directories}";
    check-borg-missing-sources-allowed = check ((data backup).source_directories_must_exist == false)
      "source_directories_must_exist is not false, a missing disk would fail the /home backup";
    check-no-borg-config-without-desktop-borg = check (!(on.services.borgmatic.configurations ? "desktop-data"))
      "data-disk alone creates a desktop-data borgmatic configuration";
    check-borg-without-data-disk-untouched = check
      (lib.filter underData (data borgOnly).source_directories == [ ]
        && lib.filter (lib.hasInfix "mnt/data") (data borgOnly).exclude_patterns == [ ]
        && !((data borgOnly) ? source_directories_must_exist && (data borgOnly).source_directories_must_exist == false))
      "desktop borg without data-disk carries data-disk settings";

    check-disabled-has-no-data-mounts = check (mountsOf off == [ ] && mountsOf on != [ ])
      "disabled module still declares ${toString (mountsOf off)}";
    check-disabled-adds-nothing-else = check
      (!(off.systemd.services ? data-disk-setup) && lib.filter (lib.hasInfix "/mnt/data") off.systemd.tmpfiles.rules == [ ])
      "disabled module still defines the setup service or the Games link";
  };
}
