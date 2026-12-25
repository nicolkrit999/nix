{ delib
, pkgs
, ...
}:
let
  # The firmware keeps one timeout per power source, and a write only changes the current one.
  kbdTimeout = pkgs.writeShellScript "kbd-backlight-timeout" ''
    led=/sys/class/leds/dell::kbd_backlight
    [ -w "$led/stop_timeout" ] || exit 0
    if [ "$(${pkgs.coreutils}/bin/cat /sys/class/power_supply/AC/online)" = 1 ]; then
      echo 30m > "$led/stop_timeout"
    else
      echo 60s > "$led/stop_timeout"
    fi
  '';

  touchpadRebind = pkgs.writeShellApplication {
    name = "touchpad-haptics-rebind";
    text = ''
      drv=/sys/bus/i2c/drivers/i2c_hid_acpi
      dev=i2c-VEN_06CB:00
      sleep 3
      for _ in $(seq 1 30); do
        [ -e "$drv/$dev" ] && break
        sleep 1
      done
      [ -e "$drv/$dev" ] || exit 0
      echo "$dev" > "$drv/unbind" || true
      sleep 1
      echo "$dev" > "$drv/bind" || true
    '';
  };

  touchpadRebindTrigger = pkgs.writeShellApplication {
    name = "touchpad-haptics-rebind-trigger";
    runtimeInputs = [ pkgs.systemd pkgs.coreutils ];
    text = ''
      sleep 15
      systemctl start touchpad-haptics-rebind.service
      touch "$XDG_RUNTIME_DIR/touchpad-haptics-rebound"
    '';
  };
in
delib.host {
  name = "nixos-laptop";

  nixos = {
    system.stateVersion = "25.11";
    time.hardwareClockInLocalTime = true;

    fileSystems."/home".neededForBoot = true;

    imports = [
      (import ../../templates/installer/hardware-select.nix {
        original = ./hardware-configuration.nix;
        luks = true;
      })

      # Host-specific sops secrets (common ones live in
      # users/krit/common/toplevel/sops-secrets.nix, enabled via default.nix)
      (
        { config, lib, ... }:
        {
          sops.secrets."krit-local-password".neededForUsers = true;

          users.users.${config.myconfig.constants.user}.hashedPasswordFile = config.sops.secrets.krit-local-password.path;
          users.users.root.hashedPasswordFile = config.sops.secrets.krit-local-password.path;

          security.polkit.extraConfig = ''
            polkit.addRule(function (action, subject) {
              if (action.id == "org.freedesktop.systemd1.manage-units" &&
                  action.lookup("unit") == "touchpad-haptics-rebind.service" &&
                  action.lookup("verb") == "start" &&
                  subject.user == "${config.myconfig.constants.user}") {
                return polkit.Result.YES;
              }
            });
          '';

          # GitHub PAT for nix
          nix.extraOptions = lib.mkIf config.myconfig.krit.commonSopsSecrets.personalSecrets ''
            !include ${config.sops.secrets.github_fg_pat_token_nix.path}
          '';
        }
      )

      # Wire sops secrets to services
      ../../templates/krit/sops/service-wiring.nix
    ];

    sops = {
      defaultSopsFile = ./nixos-laptop-secrets-sops.yaml;
      defaultSopsFormat = "yaml";
      age.sshKeyPaths = [ "/persist/etc/ssh/ssh_host_ed25519_key" ];
    };

    nix.settings.max-jobs = 6;

    # Adaptive battery charging is set in BIOS setup (Battery Configuration), not here:
    # a BIOS admin password is set, so dell-wmi-sysman writes are rejected (EOPNOTSUPP).

    services.udev = {
      packages = [ pkgs.brightnessctl ];
      extraRules = ''
        ACTION=="add", SUBSYSTEM=="leds", KERNEL=="dell::kbd_backlight", RUN+="${kbdTimeout}"
        ACTION=="change", SUBSYSTEM=="power_supply", KERNEL=="AC", RUN+="${kbdTimeout}"
      '';
    };

    systemd = {
      services = {
        # The touchpad firmware haptic engine intermittently stays off after power-on; a driver rebind re-enables it.
        # Boot rebinds are triggered from the user session (touchpad-haptics-rebind-boot): rebinding before login did not restore haptics, the same rebind in-session did (2026-10-26). Resume stays system-triggered.
        # Temporary: remove once firmware/kernel init haptics reliably.
        touchpad-haptics-rebind = {
          description = "Rebind the touchpad i2c-hid device to re-enable firmware haptics";
          wantedBy = [ "suspend.target" "hibernate.target" "hybrid-sleep.target" "suspend-then-hibernate.target" ];
          after = [ "suspend.target" "hibernate.target" "hybrid-sleep.target" "suspend-then-hibernate.target" ];
          serviceConfig = {
            Type = "oneshot";
            TimeoutStartSec = "60s";
            ExecStart = "${touchpadRebind}/bin/touchpad-haptics-rebind";
            SuccessExitStatus = "0 1";
          };
        };
      };

      user.services.touchpad-haptics-rebind-boot = {
        description = "Trigger the touchpad haptics rebind once per login";
        wantedBy = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        unitConfig.ConditionPathExists = "!%t/touchpad-haptics-rebound";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${touchpadRebindTrigger}/bin/touchpad-haptics-rebind-trigger";
        };
      };
    };

    hardware.graphics = {
      enable = true;
      extraPackages = with pkgs; [
        intel-media-driver # iHD VA-API backend for Arc/Xe hardware video acceleration
        intel-compute-runtime # OpenCL support
      ];
    };

    environment.systemPackages = [ pkgs.lm_sensors ];
  };
}
