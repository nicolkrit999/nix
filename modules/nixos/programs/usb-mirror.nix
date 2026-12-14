{ delib, pkgs, lib, ... }:
let
  # Pinned rev: upstream has no release past v0.6.
  qvh = pkgs.buildGoModule {
    pname = "qvh";
    version = "0.6-unstable-2021-08-20";
    src = pkgs.fetchFromGitHub {
      owner = "danielpaulus";
      repo = "quicktime_video_hack";
      rev = "d81396e2e7758d98c2a594853b64f98b54a8a871";
      hash = "sha256-21gzqtsB52ACtFaeBV/DEi2oBlLWrJLm2+oNVaubofI=";
    };
    vendorHash = "sha256-C867AaDeosCgEg2UZXIzxBd2y/6lXGsO3ZMZ11MZHTo=";
    nativeBuildInputs = [ pkgs.pkg-config ];
    buildInputs = [
      pkgs.libusb1
      pkgs.glib
      pkgs.gst_all_1.gstreamer
      pkgs.gst_all_1.gst-plugins-base
    ];
    subPackages = [ "." ];
    doCheck = false;
    postInstall = "mv $out/bin/quicktime_video_hack $out/bin/qvh";
    meta = {
      description = "Mirror iOS screens over USB via the QuickTime protocol";
      homepage = "https://github.com/danielpaulus/quicktime_video_hack";
      license = lib.licenses.mit;
      mainProgram = "qvh";
      platforms = lib.platforms.linux;
    };
  };
  defaultIcon = pkgs.runCommand "usb-mirror.svg" { } "cp ${pkgs.papirus-icon-theme}/share/icons/Papirus/64x64/devices/smartphone.svg $out";
in
delib.module {
  name = "programs.usbMirror";

  options = delib.moduleOptions {
    enable = delib.boolOption false;
    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      description = "qvh package; null uses the pinned build from this module.";
    };
    windowTitle = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Player window title; null uses the device name reported by qvh.";
    };
    fallbackTitle = delib.strOption "USB device";
    playerPackage = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      description = "Player package; null uses pkgs.mpv.";
    };
    playerArgs = delib.listOfOption lib.types.str [
      "--demuxer-lavf-format=h264"
      "--no-cache"
      "--profile=low-latency"
      "--untimed"
      "--hwdec=auto"
    ];
    onTop = delib.boolOption false;
    startTimeout = lib.mkOption {
      type = lib.types.ints.positive;
      default = 15;
      description = "Seconds to wait for the device to enable screen mirroring after activation.";
    };
    retries = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 3;
      description = "Restarts attempted when qvh fails right after start (device still re-enumerating).";
    };
    reenumerateWait = lib.mkOption {
      type = lib.types.ints.positive;
      default = 45;
      description = "Seconds to wait for the device to re-enumerate on USB after qvh failed (the device needs 20-30 s to leave mirroring mode).";
    };
    quickFailSeconds = lib.mkOption {
      type = lib.types.ints.positive;
      default = 5;
      description = "A qvh exit with an error within this many seconds of starting counts as a retryable startup failure.";
    };
    pingTimeout = lib.mkOption {
      type = lib.types.ints.positive;
      default = 10;
      description = "Seconds to wait for qvh to report the first device ping before treating the start as failed and retrying.";
    };
    lockWait = lib.mkOption {
      type = lib.types.ints.positive;
      default = 60;
      description = "Seconds a new start waits for a previous run to finish stopping before giving up.";
    };
    usbVendorId = delib.strOption "05ac";
    udid = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Pin a device by UDID; null uses the first Apple device.";
    };
    manageUsbmuxd = delib.boolOption true;
    usbmuxdUser = delib.strOption "root";
    persistLockdown = delib.boolOption true;
    lockdownDir = delib.strOption "/var/lib/lockdown";
    desktopName = delib.strOption "USB Mirror";
    desktopComment = delib.strOption "Mirror an iPhone/iPad connected over USB (view-only)";
    desktopIcon = lib.mkOption {
      type = lib.types.str;
      default = "${defaultIcon}";
      description = "Icon name or absolute path; the default is a bundled SVG so no icon theme is needed.";
    };
    desktopCategories = delib.listOfOption lib.types.str [ "AudioVideo" "Video" ];
  };

  nixos.ifEnabled = { cfg, myconfig, ... }:
    let
      qvhPkg = if cfg.package != null then cfg.package else qvh;
      player = if cfg.playerPackage != null then cfg.playerPackage else pkgs.mpv;
      udidArgs = lib.optionals (cfg.udid != null) [ "--udid" cfg.udid ];

      usb-mirror = pkgs.writeShellApplication {
        name = "usb-mirror";
        runtimeInputs = [ qvhPkg player pkgs.coreutils pkgs.gnugrep pkgs.jq pkgs.libnotify pkgs.usbutils pkgs.util-linux ];
        text = ''
          vendor=${lib.escapeShellArg cfg.usbVendorId}
          udid=${lib.escapeShellArg (toString cfg.udid)}
          fallback_title=${lib.escapeShellArg cfg.fallbackTitle}
          fixed_title=${lib.escapeShellArg (toString cfg.windowTitle)}
          start_timeout=${toString cfg.startTimeout}
          retries=${toString cfg.retries}
          reenum_wait=${toString cfg.reenumerateWait}
          quick_fail=${toString cfg.quickFailSeconds}
          ping_timeout=${toString cfg.pingTimeout}
          lock_wait=${toString cfg.lockWait}
          player_args=(${lib.escapeShellArgs (cfg.playerArgs ++ lib.optional cfg.onTop "--ontop")})
          udid_args=(${lib.escapeShellArgs udidArgs})

          note() {
            printf 'usb-mirror: %s\n' "$1" >&2
            notify-send -a usb-mirror "USB Mirror" "$1" || true
          }

          apple_present() {
            local f
            for f in /sys/bus/usb/devices/*/idVendor; do
              [[ -r $f ]] && [[ $(<"$f") == "$vendor" ]] && return 0
            done
            return 1
          }

          usb_signature() {
            local f d
            for f in /sys/bus/usb/devices/*/idVendor; do
              [[ -r $f ]] || continue
              [[ $(<"$f") == "$vendor" ]] || continue
              d=$(dirname "$f")
              printf '%s:%s:%s;' "$(basename "$d")" "$(cat "$d/devnum" 2>/dev/null)" "$(cat "$d/bConfigurationValue" 2>/dev/null)"
            done
          }

          # Resets leave a stuck device in mirroring mode; usbreset may report an error while it re-enumerates.
          reset_device() {
            local f d
            for f in /sys/bus/usb/devices/*/idVendor; do
              [[ -r $f ]] || continue
              [[ $(<"$f") == "$vendor" ]] || continue
              d=$(dirname "$f")
              usbreset "$vendor:$(cat "$d/idProduct")" >/dev/null 2>&1 || true
            done
          }

          # qvh prints its JSON on stderr.
          device_json() {
            qvh devices 2>&1 | grep -m1 '^{' \
              | jq -c --arg u "$udid" '[.devices[]? | select($u == "" or .udid == $u)][0] // empty' 2>/dev/null || true
          }

          # A previous run may still be stopping the stream and resetting the device.
          exec 9>"''${XDG_RUNTIME_DIR:-/tmp}/usb-mirror.lock"
          if ! flock -w "$lock_wait" 9; then
            note "A previous mirror is still shutting down"
            exit 1
          fi

          for ((i = 0; i < start_timeout; i++)); do
            apple_present && break
            sleep 1
          done
          if ! apple_present; then
            note "No iPhone/iPad on USB"
            exit 1
          fi

          mirroring_ready() {
            local info
            info=$(device_json)
            [[ -n $info && $(jq -r '.screen_mirroring_enabled' <<<"$info") == "true" ]]
          }

          ensure_mirroring() {
            local i
            mirroring_ready && return 0
            timeout "$start_timeout" qvh activate "''${udid_args[@]}" >/dev/null 2>&1 || true
            for ((i = 0; i < start_timeout; i++)); do
              sleep 1
              mirroring_ready && return 0
            done
            return 1
          }

          fifo_dir=$(mktemp -d "''${XDG_RUNTIME_DIR:-/tmp}/usb-mirror.XXXXXX")
          fifo="$fifo_dir/stream.h264"
          qvh_pid=""
          player_pid=""
          streamed=""

          stop_all() {
            local drain_pid="" n
            if [[ -n $qvh_pid ]] && kill -0 "$qvh_pid" 2>/dev/null; then
              # Keep the fifo drained so qvh can stop cleanly after the player exits.
              cat <&3 >/dev/null 2>&1 &
              drain_pid=$!
              kill -INT "$qvh_pid" 2>/dev/null || true
              for ((n = 0; n < 16; n++)); do
                kill -0 "$qvh_pid" 2>/dev/null || break
                sleep 0.5
              done
              kill -TERM "$qvh_pid" 2>/dev/null || true
              wait "$qvh_pid" 2>/dev/null || true
              kill "$drain_pid" 2>/dev/null || true
              wait "$drain_pid" 2>/dev/null || true
            fi
            if [[ -n $player_pid ]] && kill -0 "$player_pid" 2>/dev/null; then
              kill -TERM "$player_pid" 2>/dev/null || true
              wait "$player_pid" 2>/dev/null || true
            fi
            qvh_pid=""
            player_pid=""
          }
          cleanup() {
            stop_all
            if [[ -n $streamed ]]; then
              reset_device
            fi
            rm -rf "$fifo_dir"
          }
          trap cleanup EXIT
          trap 'exit 130' INT TERM

          attempt=0
          last_err=""
          while :; do
            if ! ensure_mirroring; then
              note "Screen mirroring did not start; make sure the device is unlocked and connected"
              exit 1
            fi

            title=$fixed_title
            if [[ -z $title ]]; then
              title=$(device_json | jq -r '.deviceName // empty' 2>/dev/null || true)
              [[ -n $title ]] || title=$fallback_title
            fi

            exec 3>&-
            rm -f "$fifo"
            mkfifo "$fifo"
            exec 3<>"$fifo"
            errlog="$fifo_dir/qvh.log"
            : >"$errlog"

            mpv "''${player_args[@]}" --title="$title" "$fifo" &
            player_pid=$!
            sleep 0.3
            started=$SECONDS
            qvh record "$fifo" /dev/null "''${udid_args[@]}" >"$errlog" 2>&1 &
            qvh_pid=$!
            streamed=1

            # qvh logs a startup error but keeps running, so watch its log.
            hung=0
            while kill -0 "$player_pid" 2>/dev/null && kill -0 "$qvh_pid" 2>/dev/null; do
              if ((SECONDS - started <= quick_fail)) \
                && grep -q -E '"level":"error"|"error_message"' "$errlog"; then
                hung=1
                break
              fi
              if ((SECONDS - started >= ping_timeout)) && ! grep -q 'PING received' "$errlog"; then
                hung=1
                break
              fi
              sleep 0.5
            done
            qvh_rc=0
            if [[ $hung -eq 1 ]]; then
              qvh_rc=1
            elif ! kill -0 "$player_pid" 2>/dev/null; then
              player_pid=""
              stop_all
              exit 0
            else
              wait "$qvh_pid" || qvh_rc=$?
              qvh_pid=""
            fi
            elapsed=$((SECONDS - started))
            if [[ $qvh_rc -eq 0 ]]; then
              stop_all
              exit 0
            fi

            last_err=$(grep -v '^[[:space:]]*$' "$errlog" | tail -n1 || true)
            stop_all
            if [[ ($hung -eq 1 || $elapsed -le $quick_fail) && $attempt -lt $retries ]]; then
              attempt=$((attempt + 1))
              note "Waiting for the device to reset (attempt $attempt of $retries)"
              before=$(usb_signature)
              reset_device
              for ((i = 0; i < reenum_wait; i++)); do
                sleep 1
                [[ $(usb_signature) != "$before" ]] && break
              done
              sleep 1
              apple_present || { note "iPhone/iPad disconnected"; exit 1; }
              continue
            fi
            note "Mirroring failed: ''${last_err:-qvh exited with status $qvh_rc}"
            exit 1
          done
        '';
      };

      desktopItem = pkgs.makeDesktopItem {
        name = "usb-mirror";
        desktopName = cfg.desktopName;
        comment = cfg.desktopComment;
        exec = "usb-mirror";
        icon = cfg.desktopIcon;
        terminal = false;
        categories = cfg.desktopCategories;
      };

      uaccessRules = pkgs.writeTextDir "lib/udev/rules.d/70-usb-mirror.rules" ''
        SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="${cfg.usbVendorId}", TAG+="uaccess"
      '';
    in
    {
      services.usbmuxd = lib.mkIf cfg.manageUsbmuxd {
        enable = true;
        user = cfg.usbmuxdUser;
      };
      environment.persistence."/persist".directories =
        lib.mkIf (cfg.manageUsbmuxd && cfg.persistLockdown && (myconfig.services.impermanence.enable or false))
          [ cfg.lockdownDir ];
      services.udev.packages = [ uaccessRules ];
      environment.systemPackages = [ qvhPkg usb-mirror desktopItem ];
    };
}
