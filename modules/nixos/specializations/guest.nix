{ delib
, lib
, config
, options
, pkgs
, ...
}:
let
  myUserName = config.myconfig.constants.user;
  guestUid = 2000;
  guestUidStr = toString guestUid;
  # Thread-inclusive task cap of the guest slice (a browser with many tabs easily uses several
  # hundred threads); the watchdog below acts at 80% of it.
  guestTasksMax = 2048;
  outerHiddenHomes = config.myconfig.home.hiddenHomes;
  isLaptop = config.networking.hostName == "nixos-laptop";
  excludedPersistDirs = [
    "/var/lib/containers"
    "/var/lib/docker"
    "/var/lib/flatpak"
    "/var/lib/snapper"
    "/var/lib/systemd/linger"
    "/var/lib/tailscale"
  ];

  moduleOff = lib.foldl' lib.recursiveUpdate { } (
    map (path: lib.setAttrByPath ([ "myconfig" ] ++ path ++ [ "enable" ]) (lib.mkForce false)) (
      lib.filter (path: lib.hasAttrByPath ([ "myconfig" ] ++ path) options) [
        [
          "programs"
          "openlogi"
        ]
        [
          "programs"
          "thunderbird"
        ]
        [
          "services"
          "autotrash"
        ]
        [
          "services"
          "snapshots"
        ]
      ]
    )
  );

  # labwc places new windows top-left ("automatic" policy in the stock rc.xml). Seed the guest's
  # rc.xml with "center" so the welcome dialog opens centred with no reload step at login.
  guestLabwcRc = pkgs.runCommand "guest-labwc-rc.xml" { } ''
    sed -e 's|<policy>automatic</policy>|<policy>center</policy>|' \
      -e 's|<desktops number="4" />|<desktops number="1" />|' \
      -e 's|</labwc_config>|<libinput><device category="non-touch"><accelProfile>flat</accelProfile></device></libinput>\n</labwc_config>|' \
      ${pkgs.xfce4-session}/share/xfce4/labwc/labwc-rc.xml > $out
    grep -q '<policy>center</policy>' $out
    grep -q '<desktops number="1" />' $out
    grep -q '<accelProfile>flat</accelProfile>' $out
  '';

  guestWelcomeScript = pkgs.writeShellScriptBin "guest-welcome" ''
    ${pkgs.zenity}/bin/zenity --warning \
      --title="Sessione Ospite" \
      --width=420 \
      --text="<span size='large' weight='bold'>Sessione temporanea</span>\n\nTutti i dati verranno cancellati al riavvio.\nSalvare i file importanti su una chiavetta USB o servizio cloud."
  '';
in
delib.module {
  name = "specializations.guest";
  options =
    with delib;
    moduleOptions {
      enable = boolOption false;
      # Guest session UI scale (Xfce Wayland / labwc, applied with wlr-randr at session start).
      # 1.0 = untouched. Hosts with a HiDPI panel set it, e.g. nixos-laptop 1.5.
      scale = floatOption 1.0;
      scaleOutput = strOption "eDP-1"; # output the scale is applied to
    };

  nixos.ifEnabled =
    { cfg, ... }:
    let
      # Puts the host's panel (scaleOutput) in charge of the guest display: turns it ON at the
      # configured scale at 0,0 and turns every other output OFF (the guest only ever uses the panel;
      # a projector/dock plugged in just for power must not take over the session). Needed because
      # xfsettingsd writes an auto "Default" display profile at session start, and when an external
      # monitor is connected (diagnosed 2026-12-15: DP-1 "Arcus Technology") it DISABLES the laptop
      # panel and moves the whole session onto the external output: black laptop screen while
      # panel, dialog and Super+Return all run on the unseen external display.
      #   guest-scale once    : apply immediately (labwc autostart, before the welcome dialog)
      #   guest-scale         : apply, then re-apply a few times, because xfsettingsd re-profiles
      #                         shortly after xfce4-session starts (XDG autostart entry)
      guestScaleScript = pkgs.writeShellApplication {
        name = "guest-scale";
        runtimeInputs = [
          pkgs.wlr-randr
          pkgs.util-linux
          pkgs.coreutils
          pkgs.jq
        ];
        text = ''
          panel=${cfg.scaleOutput}
          scale=${toString cfg.scale}
          mode=''${1:-repeat}

          apply() {
            local err="" n
            for _ in $(seq 1 50); do
              if err=$(wlr-randr --output "$panel" --on --scale "$scale" --pos 0,0 2>&1); then
                for n in $(wlr-randr --json | jq -r --arg o "$panel" '.[] | select(.name != $o) | .name'); do
                  wlr-randr --output "$n" --off || true
                done
                return 0
              fi
              sleep 0.2
            done
            echo "wlr-randr failed after retries: $err" | logger -t guest-scale
            return 1
          }

          apply || exit 0
          [ "$mode" = once ] && exit 0
          for _ in 1 2 3 4; do
            sleep 4
            apply || true
          done
        '';
      };
      # Runs at compositor start, long before xfce4-session's XDG autostart: scale first
      # (when set) so the dialog maps already scaled, then the temporary-session warning.
      guestLabwcAutostart = pkgs.writeText "guest-labwc-autostart" ''
        # Session env into the user manager (portals need WAYLAND_DISPLAY), then reach
        # graphical-session.target.
        ${pkgs.dbus}/bin/dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE
        ${config.systemd.package}/bin/systemctl --user start --no-block guest-session.target
        (
          ${lib.optionalString (cfg.scale != 1.0) "${guestScaleScript}/bin/guest-scale once"}
          ${guestWelcomeScript}/bin/guest-welcome
        ) &
      '';
    in
    {
      myconfig.home.hiddenHomes = [ "guest" ];

      specialisation.guest.configuration = {
        system.nixos.tags = [ "guest" ];

        myconfig.home.hiddenHomes = lib.mkForce (lib.filter (n: n != "guest") outerHiddenHomes);

        imports = [
          moduleOff
          (lib.optionalAttrs (lib.hasAttrByPath [ "myconfig" "programs" "iosDevice" ] options) {
            myconfig.programs.iosDevice.user = "guest";
          })
        ];

        services = {
          displayManager = {
            autoLogin = {
              enable = lib.mkForce true;
              user = lib.mkForce "guest";
            };
            defaultSession = lib.mkForce "xfce-wayland";
          };
          xserver.desktopManager.xfce = {
            enable = lib.mkForce true;
            enableScreensaver = false;
            enableWaylandSession = true; # experimental; per-monitor fractional scale without X11 blur
          };
          avahi.enable = lib.mkForce false;
          openssh.enable = lib.mkForce false;
        };

        myconfig = {
          programs = {
            caelestia.enable = lib.mkForce false;
            agent-reach.enable = lib.mkForce false;
            claude-code.enable = lib.mkForce false;
            claude-desktop.enable = lib.mkForce false;
            codex.enable = lib.mkForce false;
            cosmic.enable = lib.mkForce false;
            driftwm.enable = lib.mkForce false;
            gnome.enable = lib.mkForce false;
            google-antigravity.enable = lib.mkForce false;
            headroom.enable = lib.mkForce false;
            herdr.enable = lib.mkForce false;
            hyprland.enable = lib.mkForce false;
            kde.enable = lib.mkForce false;
            mango.enable = lib.mkForce false;
            niri.enable = lib.mkForce false;
            nix-alien.enable = lib.mkForce false;
            nix-ld.enable = lib.mkForce false;
            noctalia.enable = lib.mkForce false;
            uxplay.enable = lib.mkForce false;
            waybar-driftwm.enable = lib.mkForce false;
            waybar-hyprland.enable = lib.mkForce false;
            waybar-mango.enable = lib.mkForce false;
            waybar-niri.enable = lib.mkForce false;
          };
          services = {
            coffee.enable = lib.mkForce false;
            hypridle.enable = lib.mkForce false;
            localsend.enable = lib.mkForce false;
            swaync.enable = lib.mkForce false;
            tailscale.enable = lib.mkForce false;
          };
          bluetooth.enable = lib.mkForce false;
          stylix.enable = lib.mkForce false;
          constants = {
            theme.catppuccin = lib.mkForce false;
          };
          mime = {
            docEditor = lib.mkForce "libreoffice";
            sheetEditor = lib.mkForce "libreoffice";
            slideEditor = lib.mkForce "libreoffice";
            mailClient = lib.mkForce "";
          };
        };

        programs.nh.clean.enable = lib.mkForce false;
        users.manageLingering = lib.mkForce false;

        virtualisation = {
          docker.enable = lib.mkForce false;
          podman.enable = lib.mkForce false;
        };

        stylix = {
          base16Scheme = lib.mkForce "${pkgs.base16-schemes}/share/themes/catppuccin-mocha.yaml";
          image = lib.mkForce (pkgs.writeText "dummy-image.png" "");
        };

        home-manager.users.${myUserName} =
          { lib, ... }:
          {
            options.stylix.enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            config.stylix.enable = lib.mkForce false;
          };

        # Laptop only, TEMPORARY: the touchpad-haptics-rebind-boot user unit (hosts/nixos-laptop/system.nix)
        # also runs in the guest session; the host polkit rule only allows the main user, so the guest
        # got a password prompt. Delete this block together with the haptics workaround
        # (memory: project_laptop_touchpad_haptics_rebind_workaround).
        security.polkit.extraConfig = lib.mkIf isLaptop ''
          polkit.addRule(function (action, subject) {
            if (action.id == "org.freedesktop.systemd1.manage-units" &&
                action.lookup("unit") == "touchpad-haptics-rebind.service" &&
                action.lookup("verb") == "start" &&
                subject.user == "guest") {
              return polkit.Result.YES;
            }
          });
        '';

        nix.settings.allowed-users = lib.mkForce [ myUserName ];

        # The guest gets the internet only: no LAN, no tailnet, no link-local (NAS, router admin
        # pages, printers, other devices). Matched on the guest uid, so the host's own traffic is
        # untouched. DNS stays open (a resolver may live on the LAN); loopback is exempt.
        # Side effects: LAN printers and LAN captive portals do not work for the guest.
        networking.firewall.extraCommands = ''
          for ipt in iptables ip6tables; do
            $ipt -N guest-out 2>/dev/null || $ipt -F guest-out
            $ipt -C OUTPUT -m owner --uid-owner ${guestUidStr} -j guest-out 2>/dev/null \
              || $ipt -I OUTPUT -m owner --uid-owner ${guestUidStr} -j guest-out
            $ipt -A guest-out -o lo -j RETURN
            $ipt -A guest-out -p udp --dport 53 -j RETURN
            $ipt -A guest-out -p tcp --dport 53 -j RETURN
          done
          for net in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 100.64.0.0/10; do
            iptables -A guest-out -d $net -j REJECT
          done
          for net in fc00::/7 fe80::/10; do
            ip6tables -A guest-out -d $net -j REJECT
          done
        '';

        # Cheap kernel info-leak / attack-surface reductions, only while the guest spec runs.
        # mkOverride 900: beats nixpkgs' own mkDefault values (e.g. kptr_restrict); a host plain value still wins.
        boot.kernel.sysctl = {
          "kernel.dmesg_restrict" = lib.mkOverride 900 1;
          "kernel.kptr_restrict" = lib.mkOverride 900 2;
          "kernel.unprivileged_bpf_disabled" = lib.mkOverride 900 1;
          "net.core.bpf_jit_harden" = lib.mkOverride 900 2;
          "kernel.yama.ptrace_scope" = lib.mkOverride 900 1;
          "fs.protected_symlinks" = lib.mkOverride 900 1;
          "fs.protected_hardlinks" = lib.mkOverride 900 1;
          "fs.protected_fifos" = lib.mkOverride 900 2;
          "fs.protected_regular" = lib.mkOverride 900 2;
        };
        sops.secrets.github_fg_pat_token_nix.mode = lib.mkForce "0400";

        environment.persistence."/persist".directories = lib.mkForce (
          map
            (d: {
              inherit (d)
                directory
                user
                group
                mode
                ;
            })
            (
              lib.filter
                (
                  d: !(lib.elem d.directory excludedPersistDirs)
                )
                config.environment.persistence."/persist".directories
            )
        );

        users = {
          users.guest = {
            isNormalUser = true;
            description = "Guest Account";
            shell = pkgs.bashInteractive;
            uid = guestUid;
            group = "guest";
            extraGroups = [
              "audio"
              "video"
            ];
            hashedPassword = "$6$Cqklpmh3CX0Cix4Y$OCx6/ud5bn72K.qQ3aSjlYWX6Yqh9XwrQHSR1GnaPRud6W4KcyU9c3eh6Oqn7bjW3O60oEYti894sqVUE1e1O0";
            createHome = true;
          };
          groups.guest.gid = guestUid;
        };

        fileSystems."/home/guest" = {
          device = "none";
          fsType = "tmpfs";
          options = [
            "gid=${guestUidStr}"
            "mode=700"
            "noatime"
            "nodev"
            "nosuid"
            "size=25%"
            "uid=${guestUidStr}"
          ];
        };

        systemd = {
          # Same cause as the haptics unit: xdg-desktop-portal.service has
          # Requisite=graphical-session.target, which the Xfce Wayland session never reaches, so
          # every portal request failed ("Dependency failed for Portal service"). Reset the
          # Requisite in the guest only; D-Bus activation then starts the portal on demand.
          # The Xfce Wayland session never reaches graphical-session.target, and a drop-in that
          # resets xdg-desktop-portal's Requisite= was loaded but not honoured (diag 2026-12-15).
          # So reach the target for real: guest-session.target binds to it, and the labwc
          # autostart starts guest-session.target (a manual start of the target is refused).
          user.targets.guest-session = {
            description = "Guest Xfce Wayland session";
            bindsTo = [ "graphical-session.target" ];
            wants = [ "graphical-session.target" ];
            before = [ "graphical-session.target" ];
          };

          tmpfiles.rules = [
            "d /var/lib/AccountsService/users 0755 root root -"
            "f /var/lib/AccountsService/users/guest 0644 root root - [User]\\nSession=xfce-wayland\\n"
            "d /home/guest/.config 0700 guest guest -"
            "d /home/guest/.config/xfce4 0700 guest guest -"
            "d /home/guest/.config/xfce4/labwc 0700 guest guest -"
            "L+ /home/guest/.config/xfce4/labwc/rc.xml - - - - ${guestLabwcRc}"
          ]
          # labwc reads `autostart` from its --config-dir at compositor start: earliest possible
          # hook for the scale and the welcome dialog (before xfce4-session and the panel).
          ++ [
            "L+ /home/guest/.config/xfce4/labwc/autostart - - - - ${guestLabwcAutostart}"
          ];
          # Resource containment for the guest cgroup (fork bombs, memory hogs, disk abuse).
          # TasksMax is the actual fork-bomb stop: logind's default cap is 33% of pid_max, i.e.
          # effectively unlimited. Memory: only the hard MemoryMax (kernel cgroup OOM kills the
          # biggest process, i.e. the hog). Do NOT add MemoryHigh or ManagedOOMMemoryPressure here
          # (stress test 2026-12-15): MemoryHigh pinned a hog at 60% for 5+ minutes (throttled, never
          # reached MemoryMax, never killed), and with no swap the reclaim pressure lands on the
          # session's file cache, so oomd killed session-N.scope (the whole login, also right after a
          # fresh login) instead of the hog. Verify with
          # `systemctl show user-${guestUidStr}.slice -p TasksMax -p MemoryMax`.
          slices."user-${guestUidStr}".sliceConfig = {
            TasksMax = guestTasksMax;
            MemoryMax = "75%";
            MemorySwapMax = 0;
            CPUWeight = 50;
            CPUQuota = "400%";
            IOWeight = 50;
          };

          # Active cleanup: the limits above only contain a fork bomb, they do not kill it. This
          # watchdog (root, cgroup v2) watches the guest slice and, when the task count stays near
          # the cap for ~4 s, kills the heaviest sub-cgroup with cgroup.kill (atomic: also catches
          # processes that fork while being killed). Memory hogs are handled by oomd/kernel OOM.
          # Autologin race (diagnosed 2026-12-15 from boot journals): on a fast boot sddm starts at
          # ~8 s, before the xe GPU is bound (~15 s). sddm then adds its seat0 display twice within
          # 6 ms, the second (greeter) display kills the autologin helper ("Process crashed",
          # exit 15) and the guest lands on the greeter with no session. Slow boots (sddm at 21-29 s,
          # after the GPU) never hit it. Wait for a DRM card and for udev to settle before sddm starts.
          services.display-manager.preStart = lib.mkBefore ''
            for _ in $(seq 1 100); do
              ${pkgs.coreutils}/bin/ls /dev/dri/card* >/dev/null 2>&1 && break
              ${pkgs.coreutils}/bin/sleep 0.3
            done
            ${config.systemd.package}/bin/udevadm settle --timeout=20 || true
          '';

          services.guest-watchdog = {
            description = "Kill runaway guest cgroups (fork bombs)";
            wantedBy = [ "multi-user.target" ];
            serviceConfig = {
              Restart = "always";
              RestartSec = 2;
              Nice = -5;
              ExecStart = lib.getExe (
                pkgs.writeShellApplication {
                  name = "guest-watchdog";
                  runtimeInputs = [
                    pkgs.coreutils
                    pkgs.util-linux
                  ];
                  text = ''
                    slice=/sys/fs/cgroup/user.slice/user-${guestUidStr}.slice
                    limit=${toString (guestTasksMax * 8 / 10)}
                    strikes=0
                    while sleep 2; do
                      if [ ! -r "$slice/pids.current" ]; then strikes=0; continue; fi
                      cur=$(<"$slice/pids.current")
                      if [ "$cur" -ge "$limit" ]; then strikes=$((strikes + 1)); else strikes=0; fi
                      [ "$strikes" -ge 2 ] || continue
                      # Descend into the child cgroup holding at least half of the tasks.
                      target=$slice
                      while :; do
                        best=""; bestn=0
                        for d in "$target"/*/; do
                          [ -r "$d/pids.current" ] || continue
                          n=$(<"$d/pids.current")
                          if [ "$n" -gt "$bestn" ]; then best=''${d%/}; bestn=$n; fi
                        done
                        tot=$(<"$target/pids.current")
                        if [ -n "$best" ] && [ $((bestn * 2)) -ge "$tot" ]; then target=$best; else break; fi
                      done
                      logger -t guest-watchdog "tasks=$cur >= $limit: killing $target"
                      echo 1 > "$target/cgroup.kill" || logger -t guest-watchdog "cgroup.kill failed for $target"
                      strikes=0
                    done
                  '';
                }
              );
            };
          };

          # No core dumps: they would be written into RAM (tmpfs home) or the host journal.
          coredump.settings.Coredump = {
            Storage = "none";
            ProcessSizeMax = 0;
          };
        };

        environment = {
          systemPackages = [
            pkgs.file-roller
            (pkgs.firefox.override {
              extraPolicies = {
                DisableFirstRunPage = true;
                DisablePocket = true;
                DisableTelemetry = true;
                DontCheckDefaultBrowser = true;
              };
            })
            pkgs.mousepad
            pkgs.xfce4-screenshooter
          ];

          # xfce4-session starts labwc with --config-dir ~/.config/xfce4/labwc, so labwc never reads
          # /etc/xdg/labwc/autostart (diagnosed 2026-12-15): use an XDG autostart entry instead.
          # labwc has no scale setting, so wlr-randr applies `specializations.guest.scale` at
          # session start (retry: the output may not be ready yet). 1.0 = no entry.
          # Errors go to the journal (tag guest-scale).
          etc."xdg/autostart/guest-scale.desktop" = lib.mkIf (cfg.scale != 1.0) {
            text = ''
              [Desktop Entry]
              Type=Application
              Name=Guest Scale
              Exec=${guestScaleScript}/bin/guest-scale
              OnlyShowIn=XFCE;
              NoDisplay=true
              Terminal=false
            '';
          };

          # graphical-session.target is never reached by the Xfce Wayland session, so the
          # host's touchpad-haptics-rebind-boot user unit (wantedBy it) never ran in the guest:
          # start it from autostart instead (only on hosts that define the unit).
          etc."xdg/autostart/guest-haptics-rebind.desktop" =
            lib.mkIf (config.systemd.user.services ? touchpad-haptics-rebind-boot)
              {
                text = ''
                  [Desktop Entry]
                  Type=Application
                  Name=Guest Touchpad Haptics Rebind
                  Exec=systemctl --user start --no-block touchpad-haptics-rebind-boot.service
                  OnlyShowIn=XFCE;
                  NoDisplay=true
                  Terminal=false
                '';
              };
        };
      };
    };
}
