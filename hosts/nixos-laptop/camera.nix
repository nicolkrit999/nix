# Intel IPU7 (Panther Lake) webcam support: hardware.ipu7, the ipu7-drivers
# kernel module and the userspace camera stack all come from nixpkgs. The
# overlay below only pins the HAL/bins sources and applies the Intel CVS
# bridge patches that the packaged revisions don't carry yet.
#
# See memory project_laptop_panther_lake_issues.md for the full hardware
# background (camera IPU at PCI 0000:00:05.0, sensor ov08x40).
{ delib
, pkgs
, lib
, ...
}:
delib.module {
  name = "krit.services.laptop.camera";
  options = delib.singleEnableOption false;

  nixos.ifEnabled =
    let
      # Patches fetched from the gossamer reference config's upstream source
      # (Omarchy's packaging tree), not vendored locally - same pattern
      # gossamer itself uses. See the CVS-bridge comment below for why these
      # are required on top of the packaged ipu75xa-camera-hal
      # revision.
      omarchyPatch =
        path: hash:
        pkgs.fetchurl {
          url = "https://raw.githubusercontent.com/omacom/omarchy-pkgs/59732a3e6fc5f158360b480ad38f479faf1f3677/pkgbuilds/${path}";
          inherit hash;
        };
    in
    {
      nixpkgs.overlays = [
        (_final: prev: {
          # Pinned to match the ipu75xa-camera-hal pin below - both come from
          # the gossamer reference config, which pins these two together
          # deliberately.
          ipu7-camera-bins = prev.ipu7-camera-bins.overrideAttrs (_old: {
            src = prev.fetchFromGitHub {
              owner = "intel";
              repo = "ipu7-camera-bins";
              rev = "403c67db6b279dd02752f11db6a34552f31a3ac5";
              hash = "sha256-Sj1jBOOegTk8tdmDN06MYEa7KmutnfSb5AEhXhoQkSc=";
            };
          });

          # Pinned to a specific upstream commit plus two Intel CVS bridge patches,
          # ported from the gossamer reference config (same laptop model). Linux 7.2
          # inserts the CVS bridge (Synaptics SVP7500) between sensor and IPU7; the
          # packaged HAL does not route through it. The patches fix the link setup
          # (stream-on -38); frames are still black, an open upstream issue (see
          # project_laptop_panther_lake_issues.md).
          ipu75xa-camera-hal = prev.ipu75xa-camera-hal.overrideAttrs (old: {
            src = prev.fetchFromGitHub {
              owner = "intel";
              repo = "ipu7-camera-hal";
              rev = "b1f6ebef12111fb5da0133b144d69dd9b001836c";
              hash = "sha256-fz3ALh2F57NWYU6D1XuKfAzES2754GfZr1xQBwfkG3U=";
            };
            patches = (old.patches or [ ]) ++ [
              (omarchyPatch "intel-ipu7-camera/0005-camhal-MediaControl-route-through-Intel-CVS-bridge.patch" "sha256-RoXRaI3RcEUc3VjOjLJYIBL7Mu1MTIkgagCy79fgf0g=")
              (omarchyPatch "intel-ipu7-camera/0006-camhal-ipu75xa-ov08x40-Intel-CVS-formats.patch" "sha256-wyZHihTekMmPfaGxdJZ6VS6dGxSHkTHOoGIyxorqhqE=")
            ];
          });
        })
      ];

      # TRIAL 2026-12-13 (kernel 7.4): the mainline intel-ipu6 driver also claims
      # the IPU7 PCI id (8086:b05d), registers an unbound intel_ipu6.psys device
      # and names entities "Intel IPU7.5 ...", so the out-of-tree psys module
      # never binds (no /dev/ipu7-psys0, HAL: "Failed to open psys device").
      # Keep mainline ipu6 from autoloading so the staging intel-ipu7 stack
      # (entities "Intel IPU7 ...", matches the HAL configs) binds instead.
      # Revert: delete this line. Pre-trial state: commit 3791f577.
      boot.blacklistedKernelModules = [ "intel_ipu6" "intel_ipu6_isys" ];
      # The staging driver returns -ENODEV from probe unless force_probe=1 (it is
      # built to defer to the mainline ipu6 driver; ipu7.c: "if (!force_probe)").
      boot.extraModprobeConfig = "options intel_ipu7 force_probe=1";

      boot.kernelModules = [ "intel_ipu7_psys" ];

      hardware.ipu7 = {
        enable = true;
        platform = "ipu75xa";
      };

      services = {
        # Tuning ported from another config for the same laptop/sensor
        # (ov08x40-uf). hardware.ipu7's own module already wires
        # services.v4l2-relayd.instances.ipu7 with generic defaults; override
        # the pipeline/label/resolution for this specific sensor.
        v4l2-relayd.instances.ipu7 = {
          cardLabel = "Built-in Front Camera (Intel ISP)";
          input = {
            # videoflip rotate-180: the ov08x40 module is mounted upside down (verified
            # live 2026-12-13: raw HAL frames inverted, flipped ones upright).
            pipeline = lib.mkForce "icamerasrc device-name=ov08x40-uf sharpness=80 saturation=10 ! videoflip method=rotate-180";
            width = 3840;
            height = 2160;
            framerate = 30;
          };
          output.format = "NV12";
        };

        # Avoid two camera stacks competing for the same sensor. Browsers see
        # the processed V4L2 loopback feed; USB cameras remain available
        # through V4L2.
        pipewire.wireplumber.extraConfig."10-camera" = {
          "wireplumber.profiles".main."monitor.libcamera" = "disabled";
        };

        # Hide unprocessed Bayer capture nodes from desktop applications. The
        # root relay can still access them. Do not use WirePlumber's
        # device.disabled rule: it can deadlock audio discovery in some
        # WirePlumber versions.
        udev.packages = [
          (pkgs.writeTextDir "lib/udev/rules.d/71-ipu7-hide-isys.rules" ''
            SUBSYSTEM=="video4linux", ATTR{name}=="Intel IPU7* ISYS Capture *", TAG-="uaccess", TAG-="seat", MODE="0600", GROUP="root"
          '')
        ];
      };

      systemd.services = {
        v4l2-relayd-ipu7 = {
          after = [ "systemd-modules-load.service" ];
          serviceConfig.RuntimeDirectory = "camera";
          # exclusive_caps exposes capture only once the relay opens its writer.
          # Refresh udev's capabilities then, so an existing desktop finds the camera.
          postStart = ''
            device=$(cat "$V4L2_DEVICE_FILE")
            for _ in $(seq 1 50); do
              if ${pkgs.v4l-utils}/bin/v4l2-ctl -d "$device" --get-fmt-video >/dev/null 2>&1; then
                ${pkgs.systemd}/bin/udevadm trigger --action=change "/sys/class/video4linux/$(basename "$device")"
                exit 0
              fi
              sleep 0.1
            done
            echo "Camera relay did not expose a capture format" >&2
            exit 1
          '';
        };

        # Release the HAL before suspend and reopen it after resume, without
        # unloading the CVS driver or disrupting the sensor's media graph.
        camera-sleep = {
          wantedBy = [ "sleep.target" ];
          before = [ "sleep.target" ];
          unitConfig.StopWhenUnneeded = true;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${pkgs.systemd}/bin/systemctl stop v4l2-relayd-ipu7.service";
            ExecStop = "${pkgs.systemd}/bin/systemctl --no-block start v4l2-relayd-ipu7.service";
          };
        };
      };
    };
}
