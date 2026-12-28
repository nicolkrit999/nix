{ delib, config, lib, ... }:
let
  commonSecrets = ../../common/sops/krit-common-secrets-sops.yaml;
  commonSecretsText = builtins.readFile commonSecrets;
  # Declared only once both keys exist in the yaml, so builds without them keep evaluating.
  hasKeys = lib.hasInfix "tgt_api_id:" commonSecretsText && lib.hasInfix "tgt_api_hash:" commonSecretsText;
in
delib.module {
  name = "krit.programs.tgt";

  nixos.always =
    { myconfig, ... }:
    lib.mkIf
      (hasKeys
        && myconfig.programs.tgt.enable
        && myconfig.krit.commonSopsSecrets.enable
        && myconfig.krit.commonSopsSecrets.personalSecrets)
      {
        sops.secrets = lib.genAttrs [ "tgt_api_id" "tgt_api_hash" ] (_: {
          sopsFile = commonSecrets;
          owner = myconfig.constants.user;
          mode = "0400";
        });
        myconfig.programs.tgt.apiIdFile = config.sops.secrets.tgt_api_id.path;
        myconfig.programs.tgt.apiHashFile = config.sops.secrets.tgt_api_hash.path;
      };
}
