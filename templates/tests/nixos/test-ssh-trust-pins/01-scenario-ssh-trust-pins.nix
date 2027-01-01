let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  host = builtins.getEnv "HOST";
  flake = builtins.getFlake "path:${flakeRoot}";
  lib = flake.inputs.nixpkgs.lib;

  isDarwinHost = host == "fx-darwin";

  fx = import ../../lib/fixture-personal.nix flake;
  fxDarwin = import ../../lib/fixture-host-darwin.nix flake;

  peerOf = {
    fx-desktop = { name = "fx-laptop"; type = "laptop"; user = "peeruser"; };
    fx-laptop = { name = "fx-desktop"; type = "desktop"; user = "peeruser"; };
  };
  mkNixos = name: fx.mk {
    hostname = name;
    type = if name == "fx-laptop" then "laptop" else "desktop";
    peer = peerOf.${name};
    modules = [{
      myconfig = {
        constants = {
          gitUserName = "Fixture";
          gitUserEmail = "fixture@example.invalid";
        };
        nh.enable = true;
        services.impermanence.enable = true;
        krit = {
          specializations.school.enable = true;
          services.nas."${lib.removePrefix "fx-" name}-borg-backup".enable = true;
          system = {
            git-ssh-signing.enable = true;
            ssh-config.gatewayAlias = true;
          };
        };
      };
    }];
  };
  mkDarwinHost = fxDarwin.mkDarwin {
    paths = map (p: fxDarwin.src + p) [
      "/modules/common/services/tailscale.nix"
      "/users/krit/common/toplevel/sops-secrets.nix"
      "/users/krit/common/toplevel/nas-identity.nix"
      "/users/krit/darwin/services/nas/ssh.nix"
      "/users/krit/darwin/services/nas/borg-backup/borg-backup-Krits-MacBook-Pro.nix"
      "/users/krit/darwin/system/ssh-config.nix"
      "/users/krit/darwin/system/git-ssh-signing.nix"
      "/modules/common/programs/shells/git.nix"
    ];
    modules = [
      ({ options, ... }: {
        homebrew.casks = [ "tailscale-app" ];
        sops.defaultSopsFile = fxDarwin.src + "/users/krit/common/sops/krit-common-secrets-sops.yaml";
        myconfig = {
          constants = {
            gitUserName = "Fixture";
            gitUserEmail = options.myconfig.krit.system.git-ssh-signing.allowedSignersEmail.default;
          };
          krit.system = {
            ssh-config.enable = true;
            git-ssh-signing.enable = true;
          };
        };
      })
    ];
  };

  sys = if isDarwinHost then mkDarwinHost else mkNixos host;
  cfg = sys.config;
  user = cfg.myconfig.constants.user;
  hmNixos = cfg.home-manager.users.${user};
  hmHome = (flake.inputs.denix.lib.configurations {
    moduleSystem = "home";
    homeManagerUser = "krit";
    extensions = with flake.inputs.denix.lib.extensions; [
      args
      (base.withConfig {
        args.enable = true;
        rices.enable = false;
      })
    ];
    specialArgs = {
      inherit (flake) inputs;
      moduleSystem = "home";
    };
    paths = [ ./fixture-home-host.nix ] ++ map (p: /. + builtins.unsafeDiscardStringContext flake.outPath + p) [
      "/modules/common/config/constants.nix"
      "/modules/nixos/config/constants-nixos.nix"
      "/modules/common/config/fonts.nix"
      "/modules/common/programs/shells/nix-alias-browser.nix"
      "/users/krit/nixos/shared/system/ssh-config.nix"
    ];
    exclude = [ ];
  })."krit@fx-home".config;

  rules = import ./rules.nix { inherit lib; };
  inherit (rules) lines fields parseExtra plain show expect noComments;

  hmKnownText = hmHome.home.file.".ssh/known_hosts".text;
  hmKnownLines = lines hmKnownText;
  nixosKnown = lib.mapAttrs (_: v: v.publicKey) cfg.programs.ssh.knownHosts;
  nixosOnlyPins = [ "nicol-nas-tailnet" ];
  nixosMirrored = removeAttrs nixosKnown nixosOnlyPins;

  keyOf = l: let f = fields l; in "${lib.elemAt f 1} ${lib.elemAt f 2}";
  hmKeysFor = h: map keyOf (lib.filter (l: lib.head (fields l) == h) hmKnownLines);

  extra = parseExtra cfg.programs.ssh.extraConfig;
  hmSettings = hmNixos.programs.ssh.settings;
  hmHomeSettings = hmHome.programs.ssh.settings;
  aliasesOf = lib.attrNames;
  commonChecks = {
    "NixOS knownHosts pins at least one host with a literal key" =
      expect "knownHosts" (nixosKnown != { } && lib.all (k: k != null && builtins.length (fields k) == 2) (lib.attrValues nixosKnown))
        "got ${show nixosKnown}";
    "known_hosts text is non-empty and every line has exactly 3 fields" =
      expect "fields" (hmKnownLines != [ ] && lib.all (l: builtins.length (fields l) == 3) hmKnownLines)
        "bad lines: ${show (lib.filter (l: builtins.length (fields l) != 3) hmKnownLines)}";
    "known_hosts has no duplicate (host, key type) pair" =
      let pairs = map (l: "${lib.elemAt (fields l) 0} ${lib.elemAt (fields l) 1}") hmKnownLines; in
      expect "dups" (lib.unique pairs == pairs) "duplicates in ${show pairs}";
    "every NixOS-pinned key appears verbatim in HM known_hosts for that host" =
      let missing = lib.filter (h: !(builtins.elem nixosMirrored.${h} (hmKeysFor h))) (lib.attrNames nixosMirrored); in
      expect "copies" (missing == [ ]) "NixOS key not in HM known_hosts (or differs) for: ${show missing}";
    "every non-github.com host pinned in HM known_hosts has a NixOS knownHosts entry" =
      let
        hmHosts = lib.unique (map (l: lib.head (fields l)) hmKnownLines);
        unpinned = lib.filter (h: !(nixosMirrored ? ${h}) && !(lib.hasSuffix "github.com" h)) hmHosts;
      in
      expect "reverse" (unpinned == [ ]) "HM pins hosts with no NixOS pin: ${show unpinned}";
  };

  nas = cfg.myconfig.krit.services.nas;
  nasPin = cfg.programs.ssh.knownHosts."nicol-nas-tailnet" or { hostNames = [ ]; publicKey = ""; };
  gatewayOpt = sys.options.myconfig.krit.system.ssh-config.gatewayAlias;
  noGateway = (sys.extendModules { modules = [{ myconfig.krit.system.ssh-config.gatewayAlias = lib.mkForce false; }]; }).config;
  withSshfs = (sys.extendModules { modules = [{ myconfig.krit.services.nas.sshfs.enable = lib.mkForce true; }]; }).config;
  sshfsOptions = withSshfs.fileSystems."${nas.mountRoot}/ssh/system_root".options;
  borgSshCommands = lib.mapAttrsToList (_: c: c.ssh_command or "") cfg.services.borgmatic.configurations;

  peer = peerOf.${host}.name;
  peerUser = peerOf.${host}.user;
  hmAliases = hmNixos.home.shellAliases;
  isLaptop = host == "fx-laptop";
  peerOpts = plain (hmSettings.${peer} or { });
  authFiles = cfg.services.openssh.authorizedKeysFiles;

  schoolSpec = cfg.specialisation.school.configuration;
  schoolKnown = if isDarwinHost then { } else (schoolSpec.config or schoolSpec).programs.ssh.knownHosts;
  schoolGithubPin = (schoolKnown."github.com" or { publicKey = ""; }).publicKey;

  nixosOnlyChecks = {
    "peer Host entry exists in NixOS extraConfig and HM settings, with the tailnet name, user and identity, and never for the host itself" =
      let
        norm = s: lib.mapAttrs (_: toString) s;
        want = { HostName = peer; User = peerUser; IdentitiesOnly = "yes"; IdentityFile = "/home/${user}/.ssh/id_github"; };
      in
      expect "peer-host"
        (norm (extra.${peer} or { }) == want && norm peerOpts == want && !(extra ? ${host}) && !(hmSettings ? ${host}))
        "peer=${peer} extra=${show (extra.${peer} or null)} hm=${show peerOpts} selfInExtra=${show (extra ? ${host})} selfInHm=${show (hmSettings ? ${host})}";
    "sshd reads the runtime-provisioned id_github.pub (sops path) and keeps the default authorized_keys files; no key literal in the config" =
      expect "authorized-keys"
        (builtins.elem "%h/.ssh/id_github.pub" authFiles && builtins.elem "%h/.ssh/authorized_keys" authFiles
          && lib.all (f: lib.hasPrefix "/" f || lib.hasPrefix "%" f) authFiles
          && cfg.users.users.${user}.openssh.authorizedKeys.keys == [ ]
          && cfg.users.users.${user}.openssh.authorizedKeys.keyFiles == [ ]
          && cfg.sops.secrets.github_general_ssh_pub.path == "${cfg.users.users.${user}.home}/.ssh/id_github.pub"
          && cfg.sops.secrets.github_general_ssh_pub.owner == user)
        "authorizedKeysFiles=${show authFiles} keys=${show cfg.users.users.${user}.openssh.authorizedKeys.keys}";
    "ssh-<peer> alias exists for the peer only, never for the host itself" =
      expect "ssh-alias"
        (hmAliases."ssh-${peer}" or "" == "ssh ${peer}" && !(hmAliases ? "ssh-${host}"))
        "aliases=${show (lib.filterAttrs (n: _: lib.hasPrefix "ssh-" n) hmAliases)}";
    "remote-build aliases (sw-/swboot-/build-laptop-with-desktop) exist only on the laptop and use the desktop peer Host entry" =
      let
        sw = hmAliases.sw-laptop-with-desktop or "";
        bd = hmAliases.build-laptop-with-desktop or "";
        bt = hmAliases.swboot-laptop-with-desktop or "";
        pre = verb: "cd ~/${cfg.myconfig.constants.flakeDir} && git add -A && nh os ${verb} ";
        flags = "--hostname fx-laptop --build-host ${peerUser}@fx-desktop; ssh ${peerUser}@fx-desktop \"sh -c '[ -L ~/result ] && readlink ~/result | grep -q ^/nix/store/ && rm -f ~/result; true'\"";
      in
      expect "remote-build"
        (if isLaptop
        then lib.hasPrefix (pre "switch") sw && lib.hasSuffix flags sw && lib.hasPrefix (pre "build") bd && lib.hasSuffix flags bd
          && lib.hasPrefix (pre "boot") bt && lib.hasSuffix flags bt
        else sw == "" && bd == "" && bt == "")
        "sw=${show sw} build=${show bd} boot=${show bt}";
    "school specialisation pins github.com system-wide with the same ed25519 key as the standalone-home known_hosts; the base config has no such pin" =
      expect "school-github-pin"
        (lib.hasPrefix "ssh-ed25519 " schoolGithubPin && builtins.length (fields schoolGithubPin) == 2
          && builtins.elem schoolGithubPin (hmKeysFor "github.com") && !(nixosKnown ? "github.com"))
        "school pin=${show schoolGithubPin} hm github keys=${show (hmKeysFor "github.com")} base pins github=${show (nixosKnown ? "github.com")}";
    "control: the school pin comparison fails for a wrong key (the equality can fail)" =
      expect "ctl-school-github-pin"
        (!(builtins.elem "ssh-ed25519 AAAAnot-the-github-key" (hmKeysFor "github.com")) && builtins.elem schoolGithubPin (hmKeysFor "github.com"))
        "the HM key list accepts an arbitrary key or lacks the school pin: ${show (hmKeysFor "github.com")}";
    "NAS ed25519 key is pinned for both the FQDN and the tailnet IP (NixOS-only pin, exempt from the HM mirror)" =
      expect "nas-pin"
        (lib.hasPrefix "ssh-ed25519 " nasPin.publicKey && nasPin.publicKey == nas.hostKey
          && builtins.elem nas.host nasPin.hostNames && builtins.elem nas.tailnetIp nasPin.hostNames
          && (extra."nicol-nas".HostName or "") == nas.host)
        "got ${show nasPin} (nas.host=${nas.host} tailnetIp=${nas.tailnetIp}, Host nicol-nas HostName=${show (extra."nicol-nas".HostName or null)})";
    "borgmatic ssh_command and the sshfs mount carry no StrictHostKeyChecking override" =
      let bad = lib.filter (c: lib.hasInfix "StrictHostKeyChecking" c) (borgSshCommands ++ sshfsOptions); in
      expect "no-strict-off" (borgSshCommands != [ ] && sshfsOptions != [ ] && bad == [ ]) "got ${show bad}";
    "ssh-config.gatewayAlias exists, defaults to false and is the only switch for the gateway alias" =
      let noExtra = parseExtra noGateway.programs.ssh.extraConfig; in
      expect "gateway-opt"
        (gatewayOpt.default == false && cfg.myconfig.krit.system.ssh-config.gatewayAlias
          && !(noExtra ? gateway) && !(noGateway.home-manager.users.${user}.programs.ssh.settings ? gateway))
        "default=${show gatewayOpt.default} real=${show cfg.myconfig.krit.system.ssh-config.gatewayAlias} extraWithout=${show (noExtra ? gateway)}";
    "Host alias set: NixOS extraConfig == HM programs.ssh.settings" =
      expect "aliases" (aliasesOf extra == aliasesOf hmSettings)
        "extraConfig=${show (aliasesOf extra)} hm=${show (aliasesOf hmSettings)}";
    "Host option values: NixOS extraConfig == HM settings, per alias" =
      let
        norm = s: lib.mapAttrs (_: toString) (plain s);
        bad = lib.filter (a: norm (extra.${a} or { }) != norm (hmSettings.${a} or { })) (aliasesOf hmSettings);
      in
      expect "values" (bad == [ ]) "differ for ${show bad}: extra=${show (lib.genAttrs bad (a: extra.${a} or null))} hm=${show (lib.genAttrs bad (a: plain hmSettings.${a}))}";
    "gateway alias present in both NixOS extraConfig and HM settings" =
      expect "gateway" (extra ? gateway && hmSettings ? gateway) "extra=${show (extra ? gateway)} hm=${show (hmSettings ? gateway)}";
    "standalone home settings aliases (minus *) are a subset of NixOS aliases" =
      let
        homeAliases = lib.filter (a: a != "*") (aliasesOf hmHomeSettings);
        extraAliases = lib.filter (a: !(builtins.elem a (aliasesOf extra))) homeAliases;
      in
      expect "subset" (extraAliases == [ ]) "only in standalone home: ${show extraAliases}";
    "standalone home UserKnownHostsFile covers known_hosts and known_hosts.local" =
      let v = (plain (hmHomeSettings."*" or { })).UserKnownHostsFile or ""; in
      expect "ukhf" (lib.hasInfix "~/.ssh/known_hosts " (v + " ") && lib.hasInfix "known_hosts.local" v) "got ${show v}";
    "tmpfiles creates ~/.ssh with mode 0700 owned by the user" =
      let want = "d /home/${user}/.ssh 0700 ${user} users -"; in
      expect "tmpfiles" (builtins.elem want cfg.systemd.tmpfiles.rules) "rule ${show want} not in rules";
    "gnupg agent on but SSH support off (gcr is the sole SSH agent)" =
      expect "gnupg" (cfg.programs.gnupg.agent.enable && !cfg.programs.gnupg.agent.enableSSHSupport)
        "enable=${show cfg.programs.gnupg.agent.enable} sshSupport=${show cfg.programs.gnupg.agent.enableSSHSupport}";
    "git: gpg.format == ssh, commit.gpgSign == true, allowedSignersFile set" =
      let g = hmNixos.programs.git.settings; in
      expect "git" (g.gpg.format == "ssh" && g.commit.gpgSign == true && lib.hasSuffix "/.ssh/allowed_signers" g.gpg.ssh.allowedSignersFile)
        "got ${show { fmt = g.gpg.format; sign = g.commit.gpgSign; file = g.gpg.ssh.allowedSignersFile; }}";
    "allowed_signers has one line of the form '<email> <type> <key>'" =
      let l = lines hmNixos.home.file.".ssh/allowed_signers".text; in
      expect "signers" (builtins.length l == 1 && builtins.length (fields (lib.head l)) == 3)
        "got ${show l}";
  };

  twin = mods: (sys.extendModules { modules = mods; }).config;
  borgModule = "Krits-MacBook-Pro-borg-backup";
  dOn = twin [{
    myconfig.krit = {
      services.nas.sshfs.enable = lib.mkForce true;
      services.nas.${borgModule}.enable = lib.mkForce true;
      system.git-ssh-signing.enable = lib.mkForce true;
    };
  }];
  dHm = c: c.home-manager.users.${user};
  borgText = c: c.environment.etc."borgmatic/config.yaml".text;
  sshfsScript = c: c.launchd.user.agents.sshfs-nas.script;
  pinOf = c: c.programs.ssh.knownHosts."nicol-nas-tailnet" or { hostNames = [ ]; publicKey = ""; };
  pinOk = rules.pinOk { inherit nas pinOf; };
  borgTrustOk = rules.borgTrustOk { inherit nas borgText; };
  sshfsTrustOk = rules.sshfsTrustOk { inherit sshfsScript; };
  gitFailures = rules.gitFailures { inherit user dHm; };

  dBroken = twin [{
    programs.ssh.knownHosts = lib.mkForce { };
    environment.etc."borgmatic/config.yaml".text = lib.mkForce (builtins.replaceStrings [ "IdentitiesOnly=yes" ] [ "StrictHostKeyChecking=accept-new" ] (borgText dOn));
    launchd.user.agents.sshfs-nas.script = lib.mkForce (sshfsScript dOn + "\n  -o StrictHostKeyChecking=accept-new\n");
    myconfig.krit.system.git-ssh-signing.extraAllowedSigners = lib.mkForce [ ];
    home-manager.users.${user}.programs.git.signing.signByDefault = lib.mkForce false;
  }];

  dOvr = twin [{
    home-manager.users.${user}.programs.git = {
      signing.signByDefault = lib.mkOverride 90 false;
      settings = {
        commit.gpgSign = lib.mkOverride 90 false;
        gpg.format = lib.mkOverride 90 "openpgp";
        gpg.ssh.allowedSignersFile = lib.mkOverride 90 "/override";
        user.signingKey = lib.mkOverride 90 "/override";
        probe.forced = lib.mkMerge [ (lib.mkForce "forced") (lib.mkOverride 90 "over") ];
        probe.plain = lib.mkMerge [ "plain" (lib.mkOverride 90 "over") ];
      };
    };
  }];
  ovrIni = (dHm dOvr).programs.git.iniContent;
  pinOn = pinOf dOn;

  darwinChecks = {
    "knownHosts pins at least one host with a literal key" = commonChecks."NixOS knownHosts pins at least one host with a literal key";
  };

  darwinNasChecks = {
    "darwin NAS ed25519 key is pinned for both the FQDN and the tailnet IP" =
      expect "darwin-nas-pin"
        (pinOk cfg && ((plain hmSettings."nicol-nas").HostName or "") == nas.host)
        "got ${show (pinOf cfg)} (nas.host=${nas.host} tailnetIp=${nas.tailnetIp}, Host nicol-nas HostName=${show ((plain hmSettings."nicol-nas").HostName or null)})";
    "darwin borg: FQDN repo of the pinned host, IdentitiesOnly=yes, no host-key override" =
      expect "darwin-borg" (borgTrustOk dOn pinOn)
        "repositories=${show (builtins.fromJSON (borgText dOn)).repositories} ssh_command=${show (builtins.fromJSON (borgText dOn)).ssh_command or null}";
    "darwin sshfs script connects to a pinned host and carries no host-key override" =
      expect "darwin-sshfs" (sshfsTrustOk dOn pinOn) "script code: ${noComments (sshfsScript dOn)}";
    "control: darwin pin check fails with the knownHosts emptied" =
      expect "ctl-pin" (!(pinOk dBroken)) "pinOk accepted a host without the NAS pin";
    "control: darwin borg check fails with accept-new and no IdentitiesOnly" =
      expect "ctl-borg" (!(borgTrustOk dBroken pinOn)) "borgTrustOk accepted StrictHostKeyChecking=accept-new";
    "control: darwin sshfs check fails with accept-new appended" =
      expect "ctl-sshfs" (!(sshfsTrustOk dBroken pinOn)) "sshfsTrustOk accepted StrictHostKeyChecking=accept-new";
  };

  darwinGitChecks = {
    "darwin git signing: ssh format under ~/.ssh, school include, allowed_signers incl. school principal, tag+commit signed (iniContent)" =
      let f = gitFailures dOn; in expect "darwin-git" (f == [ ]) "failures: ${show f}";
    "darwin git signing stays overridable at priority 90 (no mkForce on signByDefault, gpgSign, format, key, allowedSignersFile)" =
      expect "darwin-git-force"
        (!(dHm dOvr).programs.git.signing.signByDefault && ovrIni.commit.gpgSign == false && ovrIni.gpg.format == "openpgp"
          && ovrIni.user.signingKey == "/override" && ovrIni.gpg.ssh.allowedSignersFile == "/override")
        "signByDefault=${show (dHm dOvr).programs.git.signing.signByDefault} ini=${show { c = ovrIni.commit.gpgSign or null; f = ovrIni.gpg.format or null; k = ovrIni.user.signingKey or null; a = ovrIni.gpg.ssh.allowedSignersFile or null; }}";
    "control: a mkForce'd leaf resists the priority-90 override, a plain one does not" =
      expect "ctl-force" (ovrIni.probe.forced == "forced" && ovrIni.probe.plain == "over")
        "forced=${show ovrIni.probe.forced or null} plain=${show ovrIni.probe.plain or null}";
    "control: git check flags signByDefault forced off (missing tag.gpgSign)" =
      expect "ctl-tag" (builtins.elem "tag.gpgSign is not true" (gitFailures dBroken)) "got ${show (gitFailures dBroken)}";
    "control: git check flags a missing school principal in allowed_signers" =
      expect "ctl-school-signer" (builtins.elem "school principal missing from allowed_signers" (gitFailures dBroken)) "got ${show (gitFailures dBroken)}";
  };

  nixosGiteaKey = (mkNixos "fx-desktop").config.programs.ssh.knownHosts."[gitea-ssh.nicolkrit.ch]:2222".publicKey;
  darwinCheck = {
    "Darwin gitea pin equals the NixOS gitea pin" =
      expect "darwin-vs-nixos" (nixosKnown."[gitea-ssh.nicolkrit.ch]:2222" == nixosGiteaKey)
        "darwin=${show (nixosKnown."[gitea-ssh.nicolkrit.ch]:2222" or null)} nixos=${show nixosGiteaKey}";
  };

  final = if isDarwinHost then darwinChecks // darwinCheck // darwinNasChecks // darwinGitChecks else commonChecks // nixosOnlyChecks;
in
{
  report = lib.concatStringsSep "\n" (lib.mapAttrsToList (k: v: "${k}\t${v}") final) + "\n";
  nixosPins = lib.concatStringsSep "\n" (lib.mapAttrsToList (h: k: "${h} ${k}") nixosKnown) + "\n";
  nixosMirroredPins = lib.concatStringsSep "\n" (lib.mapAttrsToList (h: k: "${h} ${k}") nixosMirrored) + "\n";
  hmKnownHosts = if isDarwinHost then "" else hmKnownText;
  schoolPins = if isDarwinHost then "" else lib.concatStringsSep "\n" (lib.mapAttrsToList (h: k: "${h} ${k.publicKey}") (lib.filterAttrs (n: _: n == "github.com") schoolKnown)) + "\n";
  allowedSigners = (if isDarwinHost then dHm dOn else hmNixos).home.file.".ssh/allowed_signers".text;
}
