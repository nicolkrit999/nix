{ delib, ... }:
delib.host {
  name = "spec-contract";
  type = "desktop";
  homeManagerSystem = "x86_64-linux";

  myconfig = _: {
    constants = import ./base-constants.nix;

    # Enabled so specializations' lib.mkForce false is a real override:
    programs = {
      hyprland.enable = true; # guest/safe-mode/secure-travel/entertainment disable
      caelestia.enable = true; # guest/safe-mode/secure-travel disable
      noctalia.enable = true; # guest/safe-mode disable
      nix-ld.enable = true; # guest/secure-travel disable
      nix-alien.enable = true; # guest/secure-travel disable
      claude-code.enable = true; # guest/secure-travel disable
      claude-desktop.enable = true; # guest/secure-travel disable
      codex.enable = true; # guest/secure-travel disable
      herdr.enable = true; # guest/secure-travel disable
      headroom.enable = true; # guest/secure-travel disable
      zen.browser.enable = true; # secure-travel disables
      fastfetch.enable = true; # safe-mode disables
      hyprland.execOnce = [ "zapfast" ]; # deep-focus replaces
      niri.execOnce = [ "zapfast" ]; # deep-focus replaces
      mango.execOnce = [ "zapfast" "firefox --new-window https://www.youtube.com" ]; # deep-focus replaces
      driftwm = {
        enable = true; # guest/safe-mode/secure-travel/entertainment/home/school disable
        startupApps = [{ command = "zapfast"; } { command = "firefox --new-window https://www.youtube.com"; x = 0; y = 0; }]; # deep-focus replaces
        startupCameras = [{ output = "DP-1"; x = 0; y = 0; }];
      };
    };
    services = {
      tailscale.enable = true; # guest disables, secure-travel keeps it on
      localsend.enable = true; # guest/secure-travel disable
    };
    bluetooth.enable = true; # guest/secure-travel disable

    # Global specializations
    specializations = {
      deep-focus.enable = true;
      guest.enable = true;
      ryoku.enable = true;
      safe-mode.enable = true;
      secure-travel.enable = true;
    };

    krit = {
      programs.claude-code-wrappers.enable = true; # guest/secure-travel disable

      # krit specializations
      specializations = {
        entertainment.enable = true;
        home.enable = true;
        school.enable = true;
      };
    };
  };
}
