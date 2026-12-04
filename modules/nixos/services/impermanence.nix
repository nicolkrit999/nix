{ delib, inputs, ... }:
delib.module {
  name = "services.impermanence";
  options = delib.singleEnableOption false;

  nixos.always = _: {
    imports = [ inputs.impermanence.nixosModules.impermanence ];
  };

  nixos.ifEnabled = _: {
    environment.persistence."/persist" = {
      hideMounts = true; # Remove mounts from commands like lsblk as they are not real separate devices, instead they are bind mounts to the same root filesystem

      # /var/tmp must NOT be persisted: scratch space keeps stale build leftovers, temp files and locks across reboots
      directories = [
        "/etc/NetworkManager/system-connections"
        "/etc/ssh"
        "/var/cache/fscache"
        "/var/db/sudo/lectured"
        "/var/lib/NetworkManager"
        "/var/lib/bluetooth"
        "/var/lib/containers"
        "/var/lib/docker"
        "/var/lib/flatpak"
        "/var/lib/nixos"
        "/var/lib/power-profiles-daemon"
        "/var/lib/sddm"
        "/var/lib/systemd/backlight"
        "/var/lib/systemd/rfkill"
        "/var/lib/systemd/timers"
        "/var/lib/systemd/timesync"
        "/var/lib/tailscale"
      ];

      files = [
        "/etc/machine-id"
      ];
    };
  };
}
