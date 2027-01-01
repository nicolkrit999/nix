# From-scratch "personal" NixOS fixture on top of fixture-host.nix (not a real host).
#
# Usage:  fx = import ../../lib/fixture-personal.nix flake;
#   fx.disk                -> module: tmpfs root with LUKS btrfs /persist /home /var/log /nix.
#   fx.mk { hostname ? "fixture-host"; type ? "desktop"; peer ? <see below>; modules ? [ ]; }
#       -> evaluated system (`.config`, `.extendModules { modules = [ ... ]; }`).
# Base set: the repo sops wiring every real host imports, the default user, the common sops
# secrets, the ssh config and a replaced `myconfig.hosts` (this host and one fake peer), so no
# real host definition is ever read. Everything else under test must be enabled by the caller.
flake:
let
  inherit (flake.inputs.nixpkgs) lib;
  fx = import ./fixture-host.nix flake;

  hostDef = name: type: user: sshConfig: {
    inherit name type;
    homeManagerSystem = "x86_64-linux";
    myconfig.constants.user = user;
    myconfig.krit.system.ssh-config.enable = sshConfig;
    nixos.fixture = true;
  };
in
{
  inherit (fx) hmOf;

  disk = {
    boot.initrd.luks.devices.cryptroot.device = "/dev/disk/by-partlabel/fixture-luks";
    fileSystems =
      let o = lib.mkOverride 90; in
      {
        "/" = { device = o "none"; fsType = o "tmpfs"; };
      } // lib.mapAttrs
        (_: sub: { device = o "/dev/mapper/cryptroot"; fsType = o "btrfs"; options = o [ "subvol=${sub}" ]; neededForBoot = lib.mkDefault true; })
        { "/persist" = "persist"; "/home" = "home"; "/var/log" = "log"; "/nix" = "nix"; };
  };

  mk =
    { hostname ? "fixture-host"
    , type ? "desktop"
    , peer ? { name = "fixture-peer"; type = "desktop"; user = "peeruser"; }
    , modules ? [ ]
    }:
    fx.mkNixos ([
      ({ config, ... }: {
        imports = [ ../../krit/sops/service-wiring.nix ];

        sops.defaultSopsFile = "${flake.outPath}/users/krit/common/sops/krit-common-secrets-sops.yaml";
        sops.validateSopsFiles = false;
        sops.age.sshKeyPaths = [ "/persist/etc/ssh/ssh_host_ed25519_key" ];
        sops.secrets.krit-local-password.neededForUsers = true;
        users.users.${config.myconfig.constants.user}.hashedPasswordFile = config.sops.secrets.krit-local-password.path;
        users.users.root.hashedPasswordFile = config.sops.secrets.krit-local-password.path;
        nix.extraOptions = "!include ${config.sops.secrets.github_fg_pat_token_nix.path}";

        myconfig = {
          constants.hostname = lib.mkForce hostname;
          hosts = lib.mkForce {
            template-host-minimal = hostDef "template-host-minimal" "desktop" "krit" false;
            ${hostname} = hostDef hostname type "krit" true;
            ${peer.name} = hostDef peer.name peer.type peer.user true;
          };
          krit = {
            system.default-user.enable = true;
            system.ssh-config.enable = true;
            commonSopsSecrets.enable = true;
          };
        };
      })
    ] ++ modules);
}
