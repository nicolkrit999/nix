let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  lib = flake.inputs.nixpkgs.lib;
  fx = import ../../lib/fixture-host.nix flake;
  sys = fx.mkNixos [
    "${flake.outPath}/templates/krit/sops/service-wiring.nix"
    {
      sops.defaultSopsFile = "${flake.outPath}/users/krit/common/sops/krit-common-secrets-sops.yaml";
      sops.validateSopsFiles = false;
      myconfig.krit = {
        commonSopsSecrets.enable = true;
        system.default-user.enable = true;
        specializations.school.enable = true;
        services = {
          nas.smb.enable = true;
          nas.sshfs.enable = false;
          nas.opencloud-mount.enable = true;
          windows-mount = {
            enable = true;
            partuuid = "00000000-0000-0000-0000-000000000000";
          };
          cloud = {
            googleDrive.enable = true;
            onedrivePersonal.enable = true;
            pcloud.enable = true;
            protonDrive.enable = true;
          };
        };
      };
    }
  ];
  cfg = sys.config;
  my = cfg.myconfig;
  user = my.constants.user;

  check = cond: detail: if cond then "ok" else "FAIL: ${detail}";
  has = x: xs: builtins.elem x xs;
  unique = xs: builtins.length (lib.unique xs) == builtins.length xs;
  fs = cfg.fileSystems;
  fsOf = t: lib.filterAttrs (_: v: v.fsType == t) fs;
  optPrefix = p: opts: lib.findFirst (o: lib.hasPrefix p o) null opts;
  optVal = p: opts: let o = optPrefix p opts; in if o == null then "" else lib.removePrefix p o;

  smb = fsOf "cifs";
  smbNames = builtins.attrNames smb;
  smbDevHosts = lib.unique (map (v: builtins.head (lib.splitString "/" (lib.removePrefix "//" v.device))) (lib.attrValues smb));
  smbLocal = map (n: lib.removePrefix "/mnt/nicol_nas/smb/${user}/" n) smbNames;

  withSshfs = (sys.extendModules {
    modules = [{ myconfig.krit.services.nas.sshfs.enable = lib.mkForce true; }];
  }).config;
  sshfsMp = "/mnt/nicol_nas/ssh/system_root";
  sshfsFs = withSshfs.fileSystems.${sshfsMp};

  dav = fsOf "davfs";
  davPrefix = "/mnt/nicol_nas/webdav/opencloud/";
  spaces = my.krit.services.nas.opencloud-mount.spaces;

  winOpt = my.krit.services.windows-mount;
  winId = winOpt.partuuid != "" || winOpt.uuid != "";
  winUnit = lib.findFirst (m: m.where == "/mnt/windows") null cfg.systemd.mounts;
  winAuto = lib.findFirst (a: a.where == "/mnt/windows") null cfg.systemd.automounts;
  winPrep = cfg.systemd.services.windows-mount-prepare;
  winOpts = lib.splitString "," winUnit.options;
  noUuid = (sys.extendModules {
    modules = [{ myconfig.krit.services.windows-mount = { uuid = lib.mkForce ""; partuuid = lib.mkForce ""; }; }];
  }).config;
  emptySecret = opt: val: (sys.extendModules {
    modules = [
      { myconfig.krit.services.nas.sshfs.enable = lib.mkForce true; }
      { myconfig.krit.services.nas.${opt}.${val} = lib.mkForce ""; }
    ];
  }).config;
  nasFailing = needle: c: builtins.filter (a: lib.hasInfix needle a.message) (builtins.filter (a: !a.assertion) c.assertions);
  nasIdentity = my.krit.services.nas;
  winFailing = c: builtins.filter (a: lib.hasInfix "windows-mount" a.message) (builtins.filter (a: !a.assertion) c.assertions);

  mounts = my.services.rcloneMount.mounts;
  cloudModules = my.krit.services.cloud;
  cloudEnabled = builtins.filter (n: cloudModules.${n}.enable) (builtins.attrNames cloudModules);
  rcloneSecretFor = m: lib.findFirst (n: cfg.sops.secrets.${n}.path == m.configFile) null
    (builtins.filter (lib.hasPrefix "rclone_") (builtins.attrNames cfg.sops.secrets));
  hm = c: c.home-manager.users.${c.myconfig.constants.user}.systemd.user.services;
  rcloneUnit = m: (hm cfg)."rclone-mount-${m.name}";
  one = v: if builtins.isList v then builtins.concatStringsSep " " v else v;
  execOf = m: one (rcloneUnit m).Service.ExecStart;
  stateConf = m: "%S/rclone-mount/${m.name}.conf";
  preOf = m: one (rcloneUnit m).Service.ExecStartPre;
  seedScript = m: builtins.readFile (builtins.head (lib.splitString " " (preOf m)));
  mountsWith = extra: (sys.extendModules {
    modules = [{ myconfig.services.rcloneMount.mounts = extra; }];
  }).config;
  rcloneFailing = c: builtins.filter (a: lib.hasInfix "services.rcloneMount" a.message) (builtins.filter (a: !a.assertion) c.assertions);
  dupName = mountsWith [ (builtins.head mounts) ];
  emptyRemote = mountsWith [{ name = "probe"; remote = ""; configFile = "/x"; mountPoint = "/probe"; }];

  asList = v: if builtins.isList v then v else if v == null then [ ] else [ v ];
  envOf = svc: asList (svc.Service.Environment or null);
  hmUnitSets =
    [{ label = "base"; units = hm cfg; }]
    ++ lib.mapAttrsToList (n: s: { label = "spec:${n}"; units = hm s.configuration; }) cfg.specialisation;
  hmLiteralPath = lib.concatMap
    (set: lib.concatMap
      (u: map (_: "${set.label}/${u}") (builtins.filter (lib.hasInfix "$PATH") (envOf set.units.${u})))
      (builtins.attrNames set.units))
    hmUnitSets;
  sysLiteralPath = builtins.filter
    (n: builtins.any (lib.hasInfix "$PATH") (asList (cfg.systemd.services.${n}.serviceConfig.Environment or null)))
    (builtins.attrNames cfg.systemd.services);

  userCfg = cfg.users.users.${user};
  gidOf = c: toString c.users.groups.${c.users.users.${user}.group}.gid;
  uidOf = c: toString c.users.users.${user}.uid;

  checks = {
    check-user-uid-pinned = check (userCfg.uid == 1000) "users.users.${user}.uid is ${toString userCfg.uid}, expected 1000";
    check-sshfs-uid-gid = check
      (optVal "uid=" sshfsFs.options == uidOf withSshfs && optVal "gid=" sshfsFs.options == gidOf withSshfs && uidOf withSshfs != "")
      "sshfs uid=/gid= differ from the user's configured uid / primary group gid";
    check-windows-uid-gid = check
      (optVal "uid=" winOpts == uidOf cfg && optVal "gid=" winOpts == gidOf cfg && uidOf cfg != "")
      "ntfs3 uid=/gid= differ from the user's configured uid / primary group gid";
    check-davfs-uid-gid = check
      (lib.all (v: optVal "uid=" v.options == user) (lib.attrValues dav))
      "a davfs mount uid= is not the constants.user name";
    check-smb-mounts-under-user-dir = check (smbNames != [ ] && lib.all (n: lib.hasPrefix "/mnt/nicol_nas/smb/${user}/" n) smbNames)
      "cifs mounts: ${builtins.toJSON smbNames}";
    check-smb-single-nas-host = check (builtins.length smbDevHosts == 1 && lib.all (v: lib.hasPrefix "//" v.device) (lib.attrValues smb))
      "cifs device hosts: ${builtins.toJSON smbDevHosts}";
    check-smb-share-names-nonempty = check (lib.all (v: builtins.length (lib.splitString "/" (lib.removePrefix "//" v.device)) == 2 && builtins.elemAt (lib.splitString "/" (lib.removePrefix "//" v.device)) 1 != "") (lib.attrValues smb))
      "empty share name in a cifs device";
    check-smb-local-names-unique = check (unique smbLocal && lib.all (n: n != "" && !(lib.hasInfix " " n)) smbLocal)
      "localNames: ${builtins.toJSON smbLocal}";
    check-smb-credentials = check
      (lib.all (v: optVal "credentials=" v.options == cfg.sops.secrets.nas-krit-credentials.path && cfg.sops.secrets.nas-krit-credentials.path != "") (lib.attrValues smb))
      "credentials= empty or not the nas-krit-credentials sops path";
    check-smb-vers = check (lib.all (v: has "vers=3.1.1" v.options) (lib.attrValues smb)) "a cifs mount lacks vers=3.1.1";
    check-smb-automount = check (lib.all (v: has "noauto" v.options && has "x-systemd.automount" v.options && has "_netdev" v.options && has "nofail" v.options) (lib.attrValues smb))
      "a cifs mount lacks noauto/x-systemd.automount/_netdev/nofail";
    check-smb-uid-gid = check
      (lib.all (v: optVal "uid=" v.options == user && optVal "gid=" v.options == cfg.users.users.${user}.group) (lib.attrValues smb))
      "cifs uid= is not the constants.user name or gid= not the user's primary group name";
    check-smb-fsc-needs-cachefilesd = check
      (!(lib.any (v: has "fsc" v.options) (lib.attrValues smb)) || cfg.services.cachefilesd.enable)
      "fsc mounts present but services.cachefilesd disabled";
    check-smb-fsc-used = check (lib.any (v: has "fsc" v.options) (lib.attrValues smb))
      "no cifs mount uses fsc, so the cachefilesd check is vacuous";
    check-nas-root-tmpfiles = check (has "d /mnt/nicol_nas 0700 ${user} ${userCfg.group} -" cfg.systemd.tmpfiles.rules)
      "tmpfiles lacks d /mnt/nicol_nas 0700 ${user} ${userCfg.group} -";
    check-nas-identity-literals = check
      (nasIdentity.mountRoot == "/mnt/nicol_nas" && nasIdentity.tailnetIp == "100.101.189.91"
        && lib.all (v: lib.hasPrefix "//100.101.189.91/" v.device) (lib.attrValues smb)
        && lib.hasSuffix "@100.101.189.91:/" sshfsFs.device)
      "krit.services.nas mountRoot/tailnetIp changed, or cifs/sshfs devices no longer derive from them (mountRoot=${nasIdentity.mountRoot} tailnetIp=${nasIdentity.tailnetIp})";
    check-nas-root-no-looser-rule = check
      (builtins.all (r: !(lib.hasPrefix "d /mnt/nicol_nas " r) || lib.hasInfix " 0700 " r) cfg.systemd.tmpfiles.rules)
      "a tmpfiles rule creates /mnt/nicol_nas with a mode other than 0700";

    check-sshfs-disabled-no-mount = check (!(fs ? ${sshfsMp}) || my.krit.services.nas.sshfs.enable)
      "sshfs mount present although sshfs.enable=false";
    check-sshfs-when-enabled = check
      (sshfsFs.fsType == "fuse.sshfs" && has "noauto" sshfsFs.options && has "x-systemd.automount" sshfsFs.options)
      "sshfs fs wrong type or not automount";
    check-sshfs-identity = check
      (optVal "IdentityFile=" sshfsFs.options == withSshfs.sops.secrets.nas_ssh_key.path && optVal "IdentityFile=" sshfsFs.options != "")
      "IdentityFile= empty or not the nas_ssh_key sops path";
    check-sshfs-nas-user-sudo-sftp = check
      (lib.hasPrefix "${nasIdentity.user}@" sshfsFs.device && nasIdentity.user != "root"
        && lib.hasPrefix "sudo -n " (optVal "sftp_server=" sshfsFs.options))
      "sshfs device must log in as the NAS account (not root, sshd refuses root) and start the sftp server via sudo (device=${sshfsFs.device})";
    check-sshfs-no-host-key-bypass = check
      (!(lib.any (lib.hasInfix "StrictHostKeyChecking") sshfsFs.options))
      "sshfs options carry a StrictHostKeyChecking override (host key is pinned in programs.ssh.knownHosts)";
    check-sshfs-same-host-as-smb = check
      (builtins.head (lib.splitString ":" (lib.last (lib.splitString "@" sshfsFs.device))) == builtins.head smbDevHosts)
      "sshfs host ${sshfsFs.device} differs from smb host ${builtins.toJSON smbDevHosts}";

    check-davfs-count-matches-spaces = check
      (builtins.length spaces > 0 && builtins.length (builtins.attrNames dav) == builtins.length spaces)
      "davfs mounts ${toString (builtins.length (builtins.attrNames dav))} vs spaces ${toString (builtins.length spaces)}";
    check-davfs-paths = check (lib.all (n: lib.hasPrefix davPrefix n) (builtins.attrNames dav)) "davfs mount outside ${davPrefix}";
    check-davfs-automount = check (lib.all (v: has "noauto" v.options && has "x-systemd.automount" v.options) (lib.attrValues dav))
      "davfs mount lacks noauto/x-systemd.automount";
    check-davfs-device-urls = check (lib.all (v: lib.hasPrefix "https://" v.device) (lib.attrValues dav)) "davfs device is not an https URL";
    check-davfs-secrets-wired = check
      (my.krit.services.nas.opencloud-mount.secretsFile != "" && cfg.environment.etc."davfs2/secrets".source == my.krit.services.nas.opencloud-mount.secretsFile)
      "davfs2 secrets file empty or not wired to /etc/davfs2/secrets";
    check-davfs-university-0700 = check (has "d ${lib.removeSuffix "/" davPrefix}/University 0700 ${user} ${userCfg.group} -" cfg.systemd.tmpfiles.rules)
      "University dir not 0700";

    check-windows-unit-shape = check
      (winId && winUnit != null && winUnit.type == "ntfs3" && winUnit.what == "/run/windows-mount/device"
        && winAuto != null && builtins.elem "windows-mount-prepare.service" winUnit.requires)
      "windows mount must be a systemd ntfs3 mount fed by the prepare service via /run/windows-mount/device, with an automount";
    check-windows-no-force-lazy = check
      (!(has "force" winOpts) && !(lib.hasAttr "/mnt/windows" fs))
      "no 'force' option and no fstab fileSystems entry for /mnt/windows (it would use the 90 s device timeout)";
    check-windows-fast-fail-wiring = check
      (winUnit.mountConfig.TimeoutSec == "15s" && winPrep.serviceConfig.TimeoutStartSec == "30s"
        && winPrep.serviceConfig.Type == "oneshot" && has "mnt-windows.mount" winPrep.unitConfig.PartOf
        && winPrep.serviceConfig ? ExecStop)
      "short mount/prepare timeouts, oneshot prepare, PartOf mount and an ExecStop closing the mapping are required";
    check-windows-prepare-script = check
      (
        let sc = builtins.readFile winPrep.serviceConfig.ExecStart; in
        lib.hasInfix "BitLocker" sc && lib.hasInfix "--type bitlk" sc && lib.hasInfix "not set" sc && lib.hasInfix "not present" sc
        && !(lib.hasInfix "force" sc)
      )
      "prepare script must handle ntfs/BitLocker and fail fast with messages for missing device/key";
    check-windows-assertion-passes = check (winFailing cfg == [ ])
      "windows-mount assertion failing on the fixture host";
    check-windows-assertion-fires-on-empty-id = check (builtins.length (winFailing noUuid) == 1)
      "windows-mount assertion did not fire for an empty windows-mount partuuid and uuid";
    check-nas-secret-assertions = check
      (nasFailing "krit.services.nas." cfg == [ ]
        && builtins.length (nasFailing "smb.credentialsFile is empty" (emptySecret "smb" "credentialsFile")) == 1
        && builtins.length (nasFailing "sshfs.identityFile is empty" (emptySecret "sshfs" "identityFile")) == 1)
      "the fixture host must pass the nas assertions; empty smb.credentialsFile / sshfs.identityFile must each fire exactly once";

    check-rclone-enabled-matches-cloud-modules = check
      (builtins.length mounts == builtins.length cloudEnabled && mounts != [ ])
      "${toString (builtins.length mounts)} rclone mounts vs ${toString (builtins.length cloudEnabled)} enabled cloud modules";
    check-rclone-names-unique = check (unique (map (m: m.name) mounts) && lib.all (m: m.name != "") mounts)
      "rclone mount names: ${builtins.toJSON (map (m: m.name) mounts)}";
    check-rclone-fields-nonempty = check
      (lib.all (m: m.remote != "" && m.configFile != "" && m.mountPoint != "" && lib.hasSuffix ":" m.remote) mounts)
      "an rclone mount has an empty remote/configFile/mountPoint";
    check-rclone-mountpoints-unique = check
      (unique (map (m: m.mountPoint) mounts) && lib.all (m: !(fs ? ${m.mountPoint})) mounts)
      "rclone mountPoints collide with each other or a fileSystems entry";
    check-rclone-units-exist = check (lib.all (m: hm cfg ? "rclone-mount-${m.name}") mounts) "an rclone mount has no HM user unit";
    check-rclone-execstart = check
      (lib.all (m: let e = execOf m; in lib.hasInfix "--config ${stateConf m} " e && !(lib.hasInfix m.configFile e) && lib.hasInfix " ${m.remote} ${m.mountPoint} " e) mounts)
      "ExecStart lacks the writable state config / remote / mountPoint, or still points --config at the read-only configFile";
    check-rclone-config-seed = check
      (lib.all (m: lib.hasSuffix " ${stateConf m} ${m.configFile}" (preOf m) && lib.hasInfix "[ -e \"$1\" ] ||" (seedScript m) && lib.hasInfix "install" (seedScript m)) mounts)
      "ExecStartPre does not seed the state config from configFile, or the seed script does not copy only when the target is missing";
    check-rclone-no-network-online-after = check
      (lib.all (m: !(builtins.elem "network-online.target" (asList ((rcloneUnit m).Unit.After or null)))) mounts)
      "an rclone user unit orders After=network-online.target (a no-op in a user unit)";
    check-rclone-assertions-pass-on-fixture = check (rcloneFailing cfg == [ ])
      "an rcloneMount assertion fails on the fixture host";
    check-rclone-assertion-fires-on-duplicate-name = check (builtins.length (rcloneFailing dupName) == 1)
      "duplicate mount name did not trigger exactly one rcloneMount assertion";
    check-rclone-assertion-fires-on-empty-field = check (builtins.length (rcloneFailing emptyRemote) == 1)
      "empty remote did not trigger exactly one rcloneMount assertion";
    check-rclone-execstop = check
      (lib.all (m: lib.hasSuffix " -u ${m.mountPoint}" (one (rcloneUnit m).Service.ExecStop)) mounts)
      "ExecStop does not unmount the mountPoint";
    check-rclone-tmpfiles = check
      (lib.all (m: has "d ${m.mountPoint} 0755 ${user} users -" cfg.systemd.tmpfiles.rules) mounts)
      "a mountPoint has no tmpfiles rule";
    check-rclone-sops-secret-declared = check
      (lib.all (m: rcloneSecretFor m != null && cfg.sops.secrets.${rcloneSecretFor m}.owner == user) mounts)
      "an rclone configFile is not a declared rclone_* sops secret owned by the user";
    check-rclone-sops-file-has-key = check
      (lib.all (m: let n = rcloneSecretFor m; s = cfg.sops.secrets.${n}; in builtins.pathExists s.sopsFile && lib.hasInfix "\n${n}:" ("\n" + builtins.readFile s.sopsFile)) mounts)
      "sopsFile missing or lacks the rclone secret key";
    check-no-literal-PATH-in-hm-units = check (hmLiteralPath == [ ])
      "systemd does not expand $PATH in Environment=; offending HM units (base and specialisations): ${builtins.toJSON hmLiteralPath}";
    check-no-literal-PATH-in-system-units = check (sysLiteralPath == [ ])
      "offending system units: ${builtins.toJSON sysLiteralPath}";
    check-sweep-covers-school-unit = check
      (lib.any (set: set.label == "spec:school" && set.units ? rclone-mount-school-onedrive) hmUnitSets)
      "unit sweep does not see rclone-mount-school-onedrive, so the PATH sweep is incomplete";
  };
  guard = v: let r = builtins.tryEval (builtins.deepSeq v v); in if r.success then r.value else "FAIL: eval error (option missing or throw)";
in
lib.mapAttrs (_: guard) checks
