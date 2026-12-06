{ delib, lib, moduleSystem, ... }:
let
  giteaHostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHCA8VQtkhSH0wg2Xvi5FjIofM4XMo/+PrFVFdVnu/wC";

  mkPeers = myconfig:
    lib.filter (n: n != myconfig.constants.hostname) (lib.attrNames (lib.filterAttrs
      (_: h: h.nixos != { } && (h.myconfig.krit.system.ssh-config.enable or false) == true)
      myconfig.hosts));

  peerUser = myconfig: p: myconfig.hosts.${p}.myconfig.constants.user;

  mkPeerSettings = myconfig: user: peers:
    lib.genAttrs peers (p: {
      HostName = p;
      IdentityFile = "/home/${user}/.ssh/id_github";
      IdentitiesOnly = "yes";
      User = peerUser myconfig p;
    });

  mkPeerExtra = myconfig: user: peers:
    lib.concatMapStrings
      (p: ''
        Host ${p}
          HostName ${p}
          IdentityFile /home/${user}/.ssh/id_github
          IdentitiesOnly yes
          User ${peerUser myconfig p}

      '')
      peers;

  mkSshSettings = user: {
    "nicol-nas" = {
      HostName = "nicol-nas.tail9b9ae8.ts.net";
      IdentityFile = "/home/${user}/.ssh/id_github";
      IdentitiesOnly = "yes";
      User = "krit";
    };
    "github.com" = {
      IdentityFile = "/home/${user}/.ssh/id_github";
    };
    "gitea-ssh.nicolkrit.ch" = {
      IdentityFile = "/home/${user}/.ssh/id_github";
      IdentitiesOnly = "yes";
      Port = 2222;
    };
  };
in
delib.module {
  name = "krit.system.ssh-config";
  myconfig.ifEnabled.programs.nix-alias-browser.descriptionSources = [ ./ssh-config.nix ];
  options =
    with delib;
    moduleOptions {
      enable = boolOption false;
      gatewayAlias = boolOption false;
    };

  nixos.ifEnabled = { cfg, myconfig, ... }:
    let
      user = myconfig.constants.user;
      peers = mkPeers myconfig;
      hostType = n: myconfig.hosts.${n}.type;
      builders = lib.filter (n: hostType n == "desktop") peers;
      flakeDir = "~/${myconfig.constants.flakeDir}";
      # nh's remote build leaves a stray ~/result on the build host. Removed with `;` so it also runs on failure (alias exit status becomes ssh's, accepted). Only a symlink into /nix/store is deleted; run via sh -c because the remote login shell may be fish, and kept free of $ and inner quotes so every shell layer passes it through.
      remoteBuild = verb:
        let
          buildHost = "${peerUser myconfig (lib.head builders)}@${lib.head builders}";
          cleanup = "[ -L ~/result ] && readlink ~/result | grep -q ^/nix/store/ && rm -f ~/result; true";
        in
        "cd ${flakeDir} && git add -A && nh os ${verb} ${flakeDir} --hostname ${myconfig.constants.hostname} --build-host ${buildHost}; ssh ${buildHost} \"sh -c '${cleanup}'\"";
      buildAliases = lib.optionalAttrs
        (hostType myconfig.constants.hostname == "laptop" && builders != [ ] && myconfig.nh.enable)
        {
          sw-laptop-with-desktop = remoteBuild "switch"; # Switch the laptop, building on the desktop
          swboot-laptop-with-desktop = remoteBuild "boot"; # Build on the desktop, activate on next laptop boot
          build-laptop-with-desktop = remoteBuild "build"; # Build the laptop config on the desktop only
        };
    in
    {
      services.openssh.authorizedKeysFiles = [
        "%h/.ssh/id_github.pub"
      ];

      systemd.tmpfiles.rules = [
        "d /home/${myconfig.constants.user}/.ssh 0700 ${myconfig.constants.user} users -"
      ];

      programs.ssh.knownHosts = {
        "[gitea-ssh.nicolkrit.ch]:2222" = {
          publicKey = giteaHostKey;
        };
      };
      programs.ssh.extraConfig = ''
        Host nicol-nas
          HostName nicol-nas.tail9b9ae8.ts.net
          IdentityFile /home/${myconfig.constants.user}/.ssh/id_github
          IdentitiesOnly yes
          User krit

        Host github.com
          IdentityFile /home/${myconfig.constants.user}/.ssh/id_github

        Host gitea-ssh.nicolkrit.ch
          IdentityFile /home/${myconfig.constants.user}/.ssh/id_github
          IdentitiesOnly yes
          Port 2222
      '' + "\n" + mkPeerExtra myconfig user peers + lib.optionalString cfg.gatewayAlias ''

      # UniFi Cloud Gateway Fiber console shell - convenience alias so
      # `ssh gateway` works without -i. Uses the dedicated sops-managed id_gateway
      # key (same on every host, deliberately NOT id_github); its pubkey must be
      # in root's authorized_keys on the gateway (UniFi console > SSH keys).
      Host gateway
        HostName 192.168.1.1
        User root
        IdentityFile /home/${myconfig.constants.user}/.ssh/id_gateway
        IdentitiesOnly yes
    '';

      # Manage ~/.ssh/config via home-manager so leaving the school specialization rewrites the file.
      home-manager.users.${myconfig.constants.user} = _: {
        home.shellAliases =
          lib.listToAttrs (map (p: lib.nameValuePair "ssh-${p}" "ssh ${p}") peers)
          // buildAliases;
        programs.ssh = {
          enable = true;
          enableDefaultConfig = false;
          settings = mkSshSettings myconfig.constants.user
            // mkPeerSettings myconfig myconfig.constants.user peers
            // lib.optionalAttrs cfg.gatewayAlias {
            # UniFi Cloud Gateway Fiber console shell - see matching comment on
            # the system-wide extraConfig block above.
            "gateway" = {
              HostName = "192.168.1.1";
              User = "root";
              IdentityFile = "/home/${myconfig.constants.user}/.ssh/id_gateway";
              IdentitiesOnly = "yes";
            };
          };
        };
      };
    };

  # Standalone home builds have no NixOS layer: only the pinned known_hosts and ssh config are ported; tmpfiles is skipped.
  #
  # Plain `if`, not lib.mkIf: mkIf leaves option paths structurally present on NixOS/Darwin.
  home.ifEnabled =
    { myconfig, ... }:
    if moduleSystem == "home" then
      let
        user = myconfig.constants.user;
      in
      {
        # Pinned keys (gitea + GitHub official); the file is a read-only store symlink, so known_hosts.local takes new hosts.
        home.file.".ssh/known_hosts".text = ''
          [gitea-ssh.nicolkrit.ch]:2222 ${giteaHostKey}
          github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl
          github.com ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrbo5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg=
          github.com ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQowgcQnjshcLrqPEiiphnt+VTTvDP6mHBL9j1aNUkY4Ue1gvwnGLVlOhGeYrnZaMgRK6+PKCUXaDbC7qtbW8gIkhL7aGCsOr/C56SJMy/BCZfxd1nWzAOxSDPgVsmerOBYfNqltV9/hWCqBywINIR+5dIg6JTJ72pcEpEjcYgXkE2YEFXV1JHnsKgbLWNlhScqb2UmyRkQyytRLtL+38TGxkxCflmO+5Z8CSSNY7GidjMIZ7Q4zMjA2n1nGrlTDkzwDCsw+wqFPGQA179cnfGWOWRVruj16z6XyvxvjJwbz0wQZ75XK5tKSb7FNyeIEs4TT4jk+S4dhPeAUC5y+bDYirYgM4GC7uEnztnZyaVWQ7B381AK4Qdrwt51ZqExKbQpTUNn+EjqoTwvqNj4kqx5QUCI0ThS/YkOxJCXmPUWZbhjpCg56i+2aB6CmK2JGhn57K5mj0MNdBXA4/WnwH6XoPWJzK5Nyu2zB3nAZp+S5hpQs+p1vN1/wsjk=
        '';

        programs.ssh = {
          enable = true;
          enableDefaultConfig = false;
          settings = mkSshSettings user // {
            "*" = {
              # Writable sibling so TOFU can append new hosts.
              UserKnownHostsFile = "~/.ssh/known_hosts ~/.ssh/known_hosts.local";
            };
          };
        };
      }
    else
      { };
}
