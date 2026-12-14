{ delib, ... }:
delib.module {
  name = "krit.services.appimages-common";
  options = delib.singleEnableOption false;

  myconfig.ifEnabled.programs.appimages = {
    enable = true;
    # Bump: new version in `version` and `url`, then refresh `hash` (nurl / bumping-nix-pins skill).
    apps = [
      {
        pname = "actual";
        version = "26.12.0";
        url = "https://github.com/actualbudget/actual/releases/download/v26.12.0/Actual-linux-x86_64.AppImage";
        hash = "sha256-m6w9qasvkhqSVc+rGsMQ+2sww6iGSPM+XN1KKbB4jf0=";
        extraPkgs = [ ];
      }
    ];
  };
}
