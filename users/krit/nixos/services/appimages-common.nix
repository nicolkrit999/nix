{ delib, pkgs, ... }:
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
      {
        pname = "flectar-mail";
        version = "0.1.0-beta.2";
        url = "https://github.com/flectar/mail/releases/download/v0.1.0-beta.2/flectar-mail-0.1.0-beta.2-linux-x64.AppImage";
        hash = "sha256-4auDJSqvx+Nfb+Hs/GEeK4Jd2VoEDdYwtMMKlO2qHWM=";
        extraPkgs = [ ];
      }
      {
        # https://github.com/danieldaeschle/rusty-teams/releases (Rust/GPUI app, not Electron: no --no-sandbox)
        pname = "rusty-teams";
        version = "0.12.0";
        url = "https://github.com/danieldaeschle/rusty-teams/releases/download/v0.12.0/rusty-teams-0.12.0-linux-x86_64.AppImage";
        hash = "sha256-nTQ4r6q/Um5phQ3rLp8tM6u8OOuQZvzuIqbb/wfESyw=";
        # gpui only scans /usr/share/fonts, which the FHS env lacks: without a font package it panics at startup.
        extraPkgs = [ pkgs.dejavu_fonts ];
        execArgs = "";
      }
    ];
  };
}
