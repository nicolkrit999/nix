{ delib, ... }:
delib.module {
  name = "krit.services.npm-common";
  options = delib.singleEnableOption false;

  myconfig.ifEnabled.programs.npm.packages = [
    "@actual-app/cli" # Actual Budget CLI
  ];
}
