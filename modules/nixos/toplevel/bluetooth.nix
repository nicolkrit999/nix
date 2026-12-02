{ delib
, lib
, pkgs
, ...
}:
delib.module {
  name = "bluetooth";
  options =
    with delib;
    moduleOptions {
      enable = boolOption false;
      autoEnableOnBoot = boolOption true;
      # Optional public address override (empty = untouched). Must differ from the
      # adapter's real one when another OS shares it; pairings are then stored under
      # /var/lib/bluetooth/<new address>/.
      publicAddress = strOption "";
    };

  nixos.ifEnabled =
    { cfg, ... }:
    {
      hardware.bluetooth = {
        enable = true;
        powerOnBoot = cfg.autoEnableOnBoot;
      };

      services.blueman.enable = true;

      systemd.services.bluetooth-autoenable = lib.mkIf cfg.autoEnableOnBoot {
        description = "Unblock and power on Bluetooth at boot";
        wantedBy = [ "multi-user.target" ];
        after = [
          "bluetooth.service"
          "systemd-rfkill.service"
        ];
        requires = [ "bluetooth.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        path = [
          pkgs.util-linux
          pkgs.bluez
          pkgs.coreutils
        ];
        script = ''
          rfkill unblock bluetooth
          sleep 2
          bluetoothctl power on
        '';
      };

      systemd.services.bluetooth-public-address = lib.mkIf (cfg.publicAddress != "") {
        description = "Set the Bluetooth adapter public address";
        wantedBy = [ "multi-user.target" ];
        after = [ "bluetooth.service" ];
        before = [ "bluetooth-autoenable.service" ];
        requires = [ "bluetooth.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        path = [
          pkgs.bluez
          pkgs.coreutils
          pkgs.gawk
        ];
        script = ''
          target="${cfg.publicAddress}"
          temp="$(printf '%s:%02X' "''${target%:*}" $(( 16#''${target##*:} ^ 2 )))"

          current() {
            btmgmt info 2>/dev/null | awk '/^[[:space:]]*addr /{print toupper($2); exit}'
          }

          wait_for() {
            want="''${1^^}"
            for _ in $(seq 1 20); do
              [ "$(current)" = "$want" ] && return 0
              sleep 0.5
            done
            return 1
          }

          apply() {
            btmgmt power off >/dev/null 2>&1 || true
            btmgmt public-addr "$1" >/dev/null 2>&1 || true
            wait_for "$1"
          }

          for _ in $(seq 1 20); do
            [ -n "$(current)" ] && break
            sleep 0.5
          done
          if [ -z "$(current)" ]; then
            echo "bluetooth-public-address: no controller found, giving up"
            exit 1
          fi

          if [ "$(current)" = "''${target^^}" ]; then
            echo "bluetooth-public-address: already $target"
            exit 0
          fi

          echo "bluetooth-public-address: $(current) -> $target"
          if ! apply "$target"; then
            echo "bluetooth-public-address: not applied (chip kept $(current)), retrying via $temp"
            apply "$temp" || true
            apply "$target" || true
          fi

          btmgmt power on >/dev/null 2>&1 || true

          if [ "$(current)" = "''${target^^}" ]; then
            echo "bluetooth-public-address: address is now $target"
          else
            echo "bluetooth-public-address: FAILED, address is $(current)"
            exit 1
          fi
        '';
      };
    };
}
