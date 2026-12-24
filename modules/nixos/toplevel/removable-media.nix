{ delib
, lib
, pkgs
, ...
}:
delib.module {
  name = "removableMedia";
  options = delib.singleEnableOption true;

  # Phones are not block devices, so udiskie never sees them.
  myconfig.ifEnabled.programs.iosDevice.enable = lib.mkDefault true;

  nixos.ifEnabled =
    let
      udiskieConfig = (pkgs.formats.yaml { }).generate "udiskie-config.yml" {
        program_options = {
          automount = true;
          notify = true;
          tray = false;
          password_prompt = "builtin:gui";
          password_cache = false;
          file_manager = "";
        };
        # Internal disks are already excluded by udiskie's HintSystem rule; loop images are not external media.
        device_config = [{ is_loop = true; ignore = true; }];
      };
    in
    {
      services.udisks2.enable = true;

      # A system-wide user unit rather than a home-manager one, so users without a home-manager config get it too.
      systemd.user.services.udiskie = {
        description = "Automount removable drives";
        wantedBy = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        unitConfig = {
          # no automounting at a login greeter
          ConditionUser = "!@system";
          # GNOME Shell automounts on its own
          ConditionEnvironment = "!XDG_CURRENT_DESKTOP=GNOME";
        };
        serviceConfig = {
          ExecStart = "${lib.getExe' pkgs.udiskie "udiskie"} --config ${udiskieConfig}";
          Restart = "on-failure";
          RestartSec = 2;
        };
      };
    };
}
