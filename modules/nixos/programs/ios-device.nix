{ delib, pkgs, lib, ... }:
delib.module {
  name = "programs.iosDevice";

  options = delib.moduleOptions {
    enable = delib.boolOption false;
    appDocuments = delib.boolOption true;
    # Owner of the mounts; empty = constants.user
    user = delib.strOption "";
  };

  nixos.ifEnabled = { cfg, myconfig, ... }:
    let
      mirror = myconfig.programs.usbMirror;
      lockdownDir = "/var/lib/lockdown";
      mirrorPersistsLockdown =
        mirror.enable && mirror.manageUsbmuxd && mirror.persistLockdown && mirror.lockdownDir == lockdownDir;

      mounter = pkgs.writeShellApplication {
        name = "ios-device-mount";
        runtimeInputs = [ pkgs.python3 pkgs.libimobiledevice pkgs.ideviceinstaller pkgs.ifuse pkgs.libnotify pkgs.acl pkgs.util-linux ];
        text = ''
          exec python3 -I -u ${./ios-device-mount.py} "$@"
        '';
      };
    in
    {
      # usb-mirror needs root too and sets it at normal priority.
      services.usbmuxd = {
        enable = true;
        user = lib.mkDefault "root";
      };
      programs.fuse.enable = true;

      # impermanence rejects a directory listed twice.
      environment.persistence."/persist".directories =
        lib.mkIf ((myconfig.services.impermanence.enable or false) && !mirrorPersistsLockdown)
          [ lockdownDir ];

      environment.systemPackages = [
        pkgs.libimobiledevice
        pkgs.ifuse
        pkgs.ideviceinstaller
        pkgs.kdePackages.kio-extras
        pkgs.kdePackages.kio-fuse
      ];

      systemd.services.ios-device-mount = {
        description = "Mount USB-connected iPhones/iPads under /run/media";
        wantedBy = [ "multi-user.target" ];
        wants = [ "usbmuxd.service" ];
        after = [ "usbmuxd.service" ];
        serviceConfig = {
          ExecStart = lib.escapeShellArgs (
            [ (lib.getExe mounter) "--user" (if cfg.user != "" then cfg.user else myconfig.constants.user) ]
            ++ lib.optional cfg.appDocuments "--app-documents"
          );
          Restart = "on-failure";
          RestartSec = 5;
          RuntimeDirectory = "ios-device-mount";
          RuntimeDirectoryPreserve = true;
          # The daemon unmounts before its ifuse children are killed.
          KillMode = "mixed";
          TimeoutStopSec = 30;
        };
      };
    };
}
