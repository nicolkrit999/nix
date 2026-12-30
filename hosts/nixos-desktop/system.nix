{ delib
, pkgs
, ...
}:
delib.host {
  name = "nixos-desktop";

  nixos = {
    system.stateVersion = "25.11";
    time.hardwareClockInLocalTime = true;

    fileSystems."/home".neededForBoot = true;

    # Do NOT persist /var/lib/systemd/linger: a pre-login user manager starts an early
    # passwordless gnome-keyring-daemon that breaks the login-keyring unlock.

    imports = [
      (import ../../templates/installer/hardware-select.nix {
        original = ./hardware-configuration.nix;
        luks = false;
      })

      # Host-specific sops secrets (common ones live in
      # users/krit/common/toplevel/sops-secrets.nix, enabled via default.nix)
      (
        { config, lib, ... }:
        {
          sops.secrets."krit-local-password".neededForUsers = true;

          users.users.${config.myconfig.constants.user}.hashedPasswordFile = config.sops.secrets.krit-local-password.path;
          users.users.root.hashedPasswordFile = config.sops.secrets.krit-local-password.path;

          # GitHub PAT for nix
          nix.extraOptions = lib.mkIf config.myconfig.krit.commonSopsSecrets.personalSecrets ''
            !include ${config.sops.secrets.github_fg_pat_token_nix.path}
          '';
        }
      )

      # Safe mode's `xrandr --auto` would use the sensor panel as a monitor
      (
        { config, lib, ... }:
        {
          specialisation = lib.mkIf config.myconfig.specializations.safe-mode.enable {
            safemode.configuration.boot.kernelParams = [ "video=DP-3:d" ];
          };
        }
      )

      # Wire sops secrets to services
      ../../templates/krit/sops/service-wiring.nix
    ];

    # Host-specific sops config
    sops = {
      defaultSopsFile = ./nixos-desktop-secrets-sops.yaml;
      defaultSopsFormat = "yaml";
      age.sshKeyPaths = [ "/persist/etc/ssh/ssh_host_ed25519_key" ];
    };

    # Desktop-specific hardware
    boot = {
      binfmt.emulatedSystems = [ "aarch64-linux" ];
      initrd.kernelModules = [ "amdgpu" ];
      kernelModules = [ "nct6683" ]; # liquid loop temperature sensors
    };
    hardware.graphics.enable = true;

    # DP-3 = in-case sensor panel: EDID patched to non-desktop (sensor-panel-edid/make-edid.py)
    hardware.display = {
      edid.packages = [
        (pkgs.runCommand "sensor-panel-edid" { } ''
          install -Dm444 ${./sensor-panel-edid/edid-nondesktop.bin} $out/lib/firmware/edid/sensor-panel.bin
        '')
      ];
      outputs."DP-3".edid = "sensor-panel.bin";
    };

    environment.systemPackages = [ pkgs.lm_sensors ];
  };
}
