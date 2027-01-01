let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  host = builtins.getEnv "HOST";
  flake = builtins.getFlake "path:${flakeRoot}";
  lib = flake.inputs.nixpkgs.lib;
  rules = import ./rules.nix { inherit lib; };
  inherit (rules) lines fields parseExtra plain show;

  isNixos = flake.nixosConfigurations ? ${host};
  isDarwin = flake.darwinConfigurations ? ${host};
  homeNames = lib.filter (lib.hasSuffix "@${host}") (builtins.attrNames flake.homeConfigurations);
  standalone = if homeNames == [ ] then null else flake.homeConfigurations.${lib.head homeNames}.config;
  cfg =
    if isNixos then flake.nixosConfigurations.${host}.config
    else if isDarwin then flake.darwinConfigurations.${host}.config
    else if standalone != null then standalone
    else throw "hosts/${host} has no nixos, darwin or home configuration";
  isSystem = isNixos || isDarwin;
  user = cfg.myconfig.constants.user;
  hm = if isSystem then cfg.home-manager.users.${user} else cfg;

  when = on: cond: detail: if !on then "off" else if cond then "ok" else "FAIL: ${detail}";

  specs = if isNixos then lib.mapAttrs (_: s: s.configuration.config or s.configuration) cfg.specialisation else { };
  configs = { base = cfg; } // specs;
  hmOf = c: if isSystem then c.home-manager.users.${c.myconfig.constants.user} else c;

  signing = c: c.myconfig.krit.system.git-ssh-signing.enable or false;
  signed = lib.filterAttrs (_: signing) configs;
  signersOf = c: ((hmOf c).home.file.".ssh/allowed_signers" or { }).text or "";
  emailOf = c: (hmOf c).programs.git.iniContent.user.email or "";
  badIdentity = builtins.attrNames (lib.filterAttrs (_: c: !(rules.identityOk (emailOf c) (signersOf c))) signed);
  badSigning = builtins.attrNames (lib.filterAttrs
    (_: c:
      let g = (hmOf c).programs.git.iniContent; in
        !((g.gpg.format or "") == "ssh" && (g.commit.gpgSign or false) == true && lib.hasSuffix "/.ssh/allowed_signers" (g.gpg.ssh.allowedSignersFile or "")))
    signed);

  sshConfig = cfg.myconfig.krit.system.ssh-config.enable or false;
  knownOf = c: if isSystem then lib.mapAttrs (_: v: v.publicKey) (lib.filterAttrs (_: v: v.publicKey != null) c.programs.ssh.knownHosts) else { };
  known = knownOf cfg;
  hmKnownText = if standalone == null then "" else (standalone.home.file.".ssh/known_hosts" or { }).text or "";
  hmKnownLines = lines hmKnownText;
  hasHmKnown = hmKnownLines != [ ];
  mirrored = removeAttrs known [ "nicol-nas-tailnet" ];
  keyOf = l: let f = fields l; in "${lib.elemAt f 1} ${lib.elemAt f 2}";
  hmKeysFor = h: map keyOf (lib.filter (l: lib.head (fields l) == h) hmKnownLines);

  extra = if isNixos then parseExtra cfg.programs.ssh.extraConfig else { };
  hmSettings = if hm.programs.ssh.enable then hm.programs.ssh.settings else { };
  norm = s: lib.mapAttrs (_: toString) (plain s);
  aliases = hm.home.shellAliases;

  denixHosts = cfg.myconfig.hosts or { };
  peers = lib.filter (n: n != host && (extra ? ${n} || hmSettings ? ${n})) (builtins.attrNames denixHosts);
  peerBad = lib.filter
    (p:
      let want = { HostName = p; User = denixHosts.${p}.myconfig.constants.user; IdentitiesOnly = "yes"; IdentityFile = "${cfg.users.users.${user}.home}/.ssh/id_github"; };
      in norm (extra.${p} or { }) != want || norm (hmSettings.${p} or { }) != want)
    peers;
  remoteBuilds = lib.filterAttrs (n: _: lib.hasSuffix "-laptop-with-desktop" n) aliases;
  badRemote = builtins.attrNames (lib.filterAttrs
    (_: v: !((denixHosts.${host}.type or "") == "laptop" && lib.hasInfix "--hostname ${host} " v && !(lib.hasInfix "@${host}" v)))
    remoteBuilds);

  authUser = cfg.users.users.${user};
  literalKeys = builtins.attrNames (lib.filterAttrs
    (_: c: let k = c.users.users.${c.myconfig.constants.user}.openssh.authorizedKeys; in c.services.openssh.enable && (k.keys != [ ] || k.keyFiles != [ ]))
    (lib.optionalAttrs isNixos configs));
  pubSecret = if isNixos then cfg.sops.secrets.github_general_ssh_pub or null else null;

  borgCommands = c:
    if isNixos then lib.mapAttrsToList (_: b: b.ssh_command or b.settings.ssh_command or "") c.services.borgmatic.configurations
    else if c.environment.etc ? "borgmatic/config.yaml" then [ (builtins.fromJSON c.environment.etc."borgmatic/config.yaml".text).ssh_command or "" ]
    else [ ];
  sshfsOptions = c:
    if isNixos then lib.concatLists (lib.mapAttrsToList (_: f: f.options) (lib.filterAttrs (_: f: lib.hasInfix "sshfs" f.fsType) c.fileSystems))
    else if c.launchd.user.agents ? sshfs-nas then [ (rules.noComments c.launchd.user.agents.sshfs-nas.script) ]
    else [ ];
  transports = lib.optionals isSystem (lib.concatMap (c: borgCommands c ++ sshfsOptions c) (lib.attrValues configs));
  overrides = lib.filter (t: lib.hasInfix "StrictHostKeyChecking" t || lib.hasInfix "accept-new" t) transports;

  nas = cfg.myconfig.krit.services.nas;
  hasPin = known ? "nicol-nas-tailnet";
  pinOf = c: c.programs.ssh.knownHosts."nicol-nas-tailnet" or { hostNames = [ ]; publicKey = ""; };
  darwinBorg = isDarwin && cfg.environment.etc ? "borgmatic/config.yaml";
  darwinSshfs = isDarwin && cfg.launchd.user.agents ? sshfs-nas;

  schoolKnown = if specs ? school then knownOf specs.school else { };
  schoolPin = schoolKnown."github.com" or "";

  checks = {
    "git user.email is the SSH signing identity" = when (signed != { }) (badIdentity == [ ])
      "user.email is not the first allowed_signers principal in: ${show badIdentity}";
    "control: the identity comparison rejects another email" = when (signed != { })
      (!(rules.identityOk "nobody@example.invalid" (signersOf (lib.head (lib.attrValues signed))))) "identityOk accepts any email";
    "git signing: ssh format, commit signing, allowed_signers file" = when (signed != { }) (badSigning == [ ]) "wrong in: ${show badSigning}";
    "allowed_signers has one '<email> <type> <key>' line" = when (signing cfg && !isDarwin)
      (let l = lines (signersOf cfg); in builtins.length l == 1 && builtins.length (fields (lib.head l)) == 3) "got ${show (lines (signersOf cfg))}";
    "darwin git signing contract" = when (isDarwin && signing cfg)
      (rules.gitFailures { inherit user; dHm = hmOf; } cfg == [ ]) "failures: ${show (rules.gitFailures { inherit user; dHm = hmOf; } cfg)}";
    "knownHosts pins literal keys" = when (sshConfig && isSystem)
      (known != { } && lib.all (k: builtins.length (fields k) == 2) (lib.attrValues known)) "got ${show known}";
    "standalone known_hosts: 3 fields, no duplicate (host, type)" = when hasHmKnown
      (
        let pairs = map (l: lib.concatStringsSep " " (lib.take 2 (fields l))) hmKnownLines; in
        lib.all (l: builtins.length (fields l) == 3) hmKnownLines && lib.unique pairs == pairs
      ) "bad: ${show hmKnownLines}";
    "NixOS pins and standalone known_hosts mirror each other" = when (isNixos && hasHmKnown)
      (lib.all (h: builtins.elem mirrored.${h} (hmKeysFor h)) (builtins.attrNames mirrored)
        && lib.all (h: mirrored ? ${h} || lib.hasSuffix "github.com" h) (map (l: lib.head (fields l)) hmKnownLines))
      "pins=${show (builtins.attrNames mirrored)} hm=${show hmKnownLines}";
    "Host aliases and options: NixOS extraConfig == HM settings" = when (isNixos && sshConfig)
      (builtins.attrNames extra == builtins.attrNames hmSettings && lib.all (a: norm extra.${a} == norm (hmSettings.${a} or { })) (builtins.attrNames extra))
      "extraConfig=${show (builtins.attrNames extra)} hm=${show (builtins.attrNames hmSettings)}";
    "no Host entry or ssh- alias for the host itself" = when (sshConfig && isSystem)
      (!(extra ? ${host}) && !(hmSettings ? ${host}) && !(aliases ? "ssh-${host}")) "self reference to ${host}";
    "peer Host entries: tailnet name, peer user, own identity" = when (isNixos && peers != [ ]) (peerBad == [ ]) "wrong for ${show peerBad}";
    "remote-build aliases only on a laptop, for itself, built elsewhere" = when (remoteBuilds != { }) (badRemote == [ ]) "wrong: ${show badRemote}";
    "no literal key in users.users.<user> authorized keys" = when (isNixos && cfg.services.openssh.enable) (literalKeys == [ ])
      "authorizedKeys.keys/keyFiles set in: ${show literalKeys}";
    "sshd reads the sops id_github.pub next to the default files" = when (pubSecret != null && sshConfig && cfg.services.openssh.enable)
      (builtins.elem "%h/.ssh/id_github.pub" cfg.services.openssh.authorizedKeysFiles
        && builtins.elem "%h/.ssh/authorized_keys" cfg.services.openssh.authorizedKeysFiles
        && lib.all (f: lib.hasPrefix "/" f || lib.hasPrefix "%" f) cfg.services.openssh.authorizedKeysFiles
        && pubSecret.path == "${authUser.home}/.ssh/id_github.pub" && pubSecret.owner == user)
      "authorizedKeysFiles=${show cfg.services.openssh.authorizedKeysFiles}";
    "no StrictHostKeyChecking/accept-new in borg or sshfs" = when (transports != [ ]) (overrides == [ ]) "got ${show overrides}";
    "NAS pin matches krit.services.nas (FQDN and tailnet IP)" = when (isSystem && (hasPin || sshConfig))
      (rules.pinOk { inherit nas pinOf; } cfg
        && (!(hmSettings ? nicol-nas) || (plain hmSettings.nicol-nas).HostName or "" == nas.host)
        && (!(extra ? nicol-nas) || extra.nicol-nas.HostName or "" == nas.host))
      "got ${show (pinOf cfg)}";
    "darwin borg: FQDN repo of the pinned host, IdentitiesOnly=yes" = when darwinBorg
      (rules.borgTrustOk { inherit nas; borgText = c: c.environment.etc."borgmatic/config.yaml".text; } cfg (pinOf cfg)) "borg config fails the trust rule";
    "darwin sshfs connects to a pinned host" = when darwinSshfs
      (rules.sshfsTrustOk { sshfsScript = c: c.launchd.user.agents.sshfs-nas.script; } cfg (pinOf cfg)) "sshfs script fails the trust rule";
    "standalone home aliases are a subset of NixOS aliases" = when (isNixos && sshConfig && standalone != null && standalone.programs.ssh.enable)
      (lib.all (a: a == "*" || extra ? ${a}) (builtins.attrNames standalone.programs.ssh.settings)) "got ${show (builtins.attrNames standalone.programs.ssh.settings)}";
    "standalone UserKnownHostsFile covers known_hosts and known_hosts.local" = when hasHmKnown
      (
        let v = (plain (standalone.programs.ssh.settings."*" or { })).UserKnownHostsFile or ""; in
        lib.hasInfix "~/.ssh/known_hosts " (v + " ") && lib.hasInfix "known_hosts.local" v
      ) "known_hosts files not covered";
    "tmpfiles creates ~/.ssh 0700 owned by the user" = when (isNixos && sshConfig)
      (builtins.elem "d /home/${user}/.ssh 0700 ${user} users -" cfg.systemd.tmpfiles.rules) "rule missing";
    "gnupg agent keeps SSH support off" = when (isNixos && cfg.programs.gnupg.agent.enable)
      (!cfg.programs.gnupg.agent.enableSSHSupport) "enableSSHSupport is on (gcr is the sole SSH agent)";
    "school github.com pin: ed25519, in standalone known_hosts, not in base" = when (schoolPin != "")
      (lib.hasPrefix "ssh-ed25519 " schoolPin && (!hasHmKnown || builtins.elem schoolPin (hmKeysFor "github.com")) && !(known ? "github.com"))
      "school pin=${show schoolPin}";
  };

  pinLines = m: lib.mapAttrsToList (h: k: "${h} ${k}") m;
in
{
  report = lib.concatStringsSep "\n" (lib.mapAttrsToList (k: v: "${k}\t${v}") checks) + "\n";
  pins = lib.concatStringsSep "\n" (pinLines known) + "\n";
  extraPins = lib.concatStringsSep "\n" (lib.optional (schoolPin != "") "github.com ${schoolPin}" ++ hmKnownLines) + "\n";
  signers = lib.concatStringsSep "\n" (lib.concatMap (c: map (l: lib.concatStringsSep " " (lib.tail (fields l))) (lines (signersOf c))) (lib.attrValues signed)) + "\n";
}
