{ delib, config, lib, pkgs, ... }:
delib.module {
  name = "services.openrgb";

  options =
    with delib;
    moduleOptions {
      enable = boolOption false;
      package = packageOption pkgs.openrgb-with-all-plugins;
      startupProfile = allowNull (strOption null);
    };

  nixos.ifEnabled =
    { cfg, myconfig, ... }:
    {
      services.hardware.openrgb = {
        enable = true;
        inherit (cfg) package startupProfile;
      };

      # Keep server config in /var/lib/OpenRGB, shared with the GUI
      systemd.services.openrgb.environment.XDG_CONFIG_HOME = "/var/lib";

      # Re-apply the profile after resume (firmware resets RGB on wake)
      powerManagement.resumeCommands = lib.mkIf (cfg.startupProfile != null) ''
        ${config.systemd.package}/bin/systemctl --no-block try-restart openrgb.service
      '';

      # Apply once more after boot: after Windows the first apply can leave the LEDs off
      systemd.services.openrgb-reapply = lib.mkIf (cfg.startupProfile != null) {
        description = "Restart OpenRGB once after boot";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${config.systemd.package}/bin/systemctl try-restart openrgb.service";
        };
      };
      systemd.timers.openrgb-reapply = lib.mkIf (cfg.startupProfile != null) {
        wantedBy = [ "timers.target" ];
        timerConfig.OnBootSec = "90s";
      };

      environment.persistence."/persist".directories =
        lib.mkIf (myconfig.services.impermanence.enable or false) [ "/var/lib/OpenRGB" ];
    };
}
