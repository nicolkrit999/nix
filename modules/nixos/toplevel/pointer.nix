{ delib, ... }:
delib.module {
  name = "pointer";

  # Mouse acceleration off outside the desktops' own settings: Xorg sessions and the weston SDDM greeter
  nixos.always = {
    imports = [
      (
        { config, lib, pkgs, ... }:
        let
          xkb = config.services.xserver.xkb;
          mouse = config.services.libinput.mouse;
          # nixpkgs has no option for the greeter's accel-profile: its default weston command plus that key
          westonIni = (pkgs.formats.ini { }).generate "weston.ini" {
            libinput = {
              accel-profile = "flat";
              enable-tap = mouse.tapping;
              left-handed = mouse.leftHanded;
            };
            keyboard = {
              keymap_model = xkb.model;
              keymap_layout = xkb.layout;
              keymap_variant = xkb.variant;
              keymap_options = xkb.options;
            };
          };
        in
        {
          services.libinput.mouse.accelProfile = "flat";

          services.displayManager.sddm.wayland.compositorCommand =
            lib.mkIf (config.services.displayManager.sddm.wayland.compositor == "weston")
              "${lib.getExe pkgs.weston} --shell=kiosk -c ${westonIni}";
        }
      )
    ];
  };
}
