flake:
let
  fx = import ../../lib/fixture-host.nix flake;
  mkHost = key: extra: fx.mkNixos [
    {
      sops.defaultSopsFile = "${flake.outPath}/users/krit/common/sops/krit-common-secrets-sops.yaml";
      sops.validateSopsFiles = false;
      myconfig.constants.hostname = flake.inputs.nixpkgs.lib.mkForce "fixture-${key}";
      myconfig.services.impermanence.enable = true;
      myconfig.services.lanzaboote.enable = true;
      myconfig.krit.services.nas."${key}-borg-backup".enable = true;
    }
    extra
  ];
in
{
  desktop = mkHost "desktop" {
    myconfig.krit.services.data-disk = {
      enable = true;
      uuid = "00000000-0000-0000-0000-000000000000";
    };
  };
  laptop = mkHost "laptop" { };
}
