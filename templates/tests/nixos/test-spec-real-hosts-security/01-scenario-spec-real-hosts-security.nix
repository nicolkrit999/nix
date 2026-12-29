{ host }:
let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else throw "FLAKE_ROOT is not set";
  flake = builtins.getFlake "path:${flakeRoot}";
  lib = flake.inputs.nixpkgs.lib;

  sys = flake.nixosConfigurations.${host};
  base = sys.config;
  has = name: base.specialisation ? ${name};
  spec = name: base.specialisation.${name}.configuration;

  eq = what: actual: expected:
    if actual == expected then "ok"
    else "FAIL: ${what}: expected ${builtins.toJSON expected}, got ${builtins.toJSON actual}";
  yes = what: cond: if cond then "ok" else "FAIL: ${what}";
  inRule = s: lib.hasInfix s;

  des = [ "hyprland" "niri" "mango" "gnome" "kde" "cosmic" ];

  g = spec "guest";
  uid = g.users.users.guest.uid;
  gid = g.users.groups.guest.gid;
  fsOpts = g.fileSystems."/home/guest".options;
  optVal = key: lib.findFirst (o: lib.hasPrefix "${key}=" o) null fsOpts;
  user = base.myconfig.constants.user;
  excludedDirs = [ "/var/lib/systemd/linger" "/var/lib/containers" "/var/lib/docker" "/var/lib/flatpak" "/var/lib/snapper" "/var/lib/tailscale" ];
  offUnits = [ "flatpak-managed-install" "nh-clean" "snapperd" "snapper-timeline" "snapper-cleanup" "cleanup-trash" ];
  persistDirs = c: map (d: d.directory) c.environment.persistence."/persist".directories;
  patMode = c: c.sops.secrets.github_fg_pat_token_nix.mode;
  kritOffPaths = [
    [ "programs" "claude-code-wrappers" ]
    [ "services" "cloud" "googleDrive" ]
    [ "services" "cloud" "onedrivePersonal" ]
    [ "services" "cloud" "pcloud" ]
    [ "services" "cloud" "protonDrive" ]
    [ "services" "nas" "desktop-borg-backup" ]
    [ "services" "nas" "laptop-borg-backup" ]
    [ "services" "nas" "opencloud-mount" ]
    [ "services" "nas" "smb" ]
    [ "services" "nas" "sshfs" ]
    [ "services" "windows-mount" ]
    [ "services" "data-disk" ]
  ];
  kritEnable = c: p: lib.attrByPath ([ "myconfig" "krit" ] ++ p ++ [ "enable" ]) false c;
  expectedSession = "xfce-wayland";
  tmpRule = lib.findFirst (r: lib.hasInfix "AccountsService/users/guest" r && lib.hasPrefix "f " r) "" g.systemd.tmpfiles.rules;
  guestRule = suffix: lib.findFirst (r: lib.hasInfix "/home/guest/${suffix}" r) "" g.systemd.tmpfiles.rules;
  autostartRule = guestRule ".config/xfce4/labwc/autostart";
  rcRule = guestRule ".config/xfce4/labwc/rc.xml";
  drvText = rule: lib.concatMapStrings builtins.readFile (builtins.attrNames (builtins.getContext rule));
  autostartText = drvText autostartRule;
  guestScale = g.myconfig.specializations.guest.scale;
  scaled = guestScale != 1.0;
  hapticsHost = base.systemd.user.services ? touchpad-haptics-rebind-boot;

  s = spec "secure-travel";
  sysctl = s.boot.kernel.sysctl;
  sysctlExpected = {
    "kernel.kptr_restrict" = "2";
    "kernel.dmesg_restrict" = "1";
    "kernel.sysrq" = "4";
    "kernel.perf_event_paranoid" = "3";
    "kernel.unprivileged_bpf_disabled" = "1";
    "net.core.bpf_jit_harden" = "2";
    "kernel.yama.ptrace_scope" = "2";
    "net.ipv4.conf.all.accept_redirects" = "0";
    "net.ipv4.conf.default.accept_redirects" = "0";
    "net.ipv6.conf.all.accept_redirects" = "0";
    "net.ipv6.conf.default.accept_redirects" = "0";
    "net.ipv4.conf.all.send_redirects" = "0";
    "net.ipv4.conf.default.send_redirects" = "0";
    "net.ipv4.conf.all.accept_source_route" = "0";
    "net.ipv4.conf.default.accept_source_route" = "0";
    "net.ipv6.conf.all.accept_source_route" = "0";
    "net.ipv6.conf.default.accept_source_route" = "0";
    "net.ipv4.conf.all.rp_filter" = "1";
    "net.ipv4.conf.default.rp_filter" = "1";
    "net.ipv4.icmp_echo_ignore_broadcasts" = "1";
    "net.ipv4.tcp_syncookies" = "1";
    "net.ipv4.conf.all.log_martians" = "1";
    "net.ipv4.conf.default.log_martians" = "1";
  };
  sysctlChecks = lib.mapAttrs'
    (k: v: lib.nameValuePair "secure-travel: sysctl ${k} == ${v}"
      (eq "sysctl ${k}" (if sysctl ? ${k} then toString sysctl.${k} else "MISSING") v))
    sysctlExpected;

  pkgNames = pkgs: map (p: p.pname or p.name or "") pkgs;
  hasTor = builtins.elem "tor-browser" (pkgNames s.environment.systemPackages);
  hasTrayscale = builtins.elem "trayscale" (pkgNames s.home-manager.users.${user}.home.packages);
  isX86 = s.nixpkgs.hostPlatform.isx86_64 or (builtins.match "x86_64.*" s.nixpkgs.hostPlatform.system != null);

  stUser = s.home-manager.users.${user}.systemd.user;
  stWarnExec = lib.concatStringsSep " " (lib.toList (stUser.services.secure-travel-exitnode-warn.Service.ExecStart or ""));
  isProton = n: lib.hasInfix "proton" (lib.toLower n) && (lib.hasInfix "vpn" (lib.toLower n));
  protonPkgs = builtins.filter isProton (pkgNames s.environment.systemPackages ++ pkgNames s.home-manager.users.${user}.home.packages);
  autostartNames = c: builtins.filter (lib.hasPrefix "xdg/autostart/") (builtins.attrNames c.environment.etc);
  protonAutostart = builtins.filter isProton (autostartNames s)
    ++ builtins.filter (n: lib.hasPrefix "autostart/" n && isProton n) (builtins.attrNames (s.home-manager.users.${user}.xdg.configFile or { }));

  ent = spec "entertainment";

  specChecks = lib.listToAttrs (map
    (n: lib.nameValuePair "${n}: no failing assertions"
      (
        let bad = map (a: a.message) (builtins.filter (a: !a.assertion) (spec n).assertions);
        in if bad == [ ] then "ok" else "FAIL: ${n}: ${builtins.concatStringsSep " | " bad}"
      ))
    (builtins.attrNames base.specialisation));

  guestChecks = {
    "guest: users.users.guest.uid == 2000" = eq "guest uid" uid 2000;
    "guest: users.groups.guest.gid == guest uid" = eq "guest gid" gid uid;
    "guest: /home/guest tmpfs uid= matches user uid" = eq "uid opt" (optVal "uid") "uid=${toString uid}";
    "guest: /home/guest tmpfs gid= matches group gid" = eq "gid opt" (optVal "gid") "gid=${toString gid}";
    "guest: /home/guest tmpfs mode=700" = yes "mode=700 missing" (builtins.elem "mode=700" fsOpts);
    "guest: /home/guest is tmpfs and nosuid,nodev" =
      yes "fsType/nosuid/nodev" (g.fileSystems."/home/guest".fsType == "tmpfs" && builtins.elem "nosuid" fsOpts && builtins.elem "nodev" fsOpts);
    "guest: systemd slice user-<uid> declared" = yes "slice user-${toString uid} missing" (g.systemd.slices ? "user-${toString uid}");
    "guest: myconfig.services.tailscale disabled" = eq "myconfig tailscale" g.myconfig.services.tailscale.enable false;
    "guest: services.tailscale disabled" = eq "services.tailscale" g.services.tailscale.enable false;
    "guest: myconfig.services.localsend disabled" = eq "localsend" g.myconfig.services.localsend.enable false;
    "guest: openssh disabled" = eq "openssh" g.services.openssh.enable false;
    "guest: avahi disabled" = eq "avahi" g.services.avahi.enable false;
    "guest: docker disabled" = eq "docker" g.virtualisation.docker.enable false;
    "guest: podman disabled" = eq "podman" g.virtualisation.podman.enable false;
    "guest: nix allowed-users is only the main user" = eq "allowed-users" g.nix.settings.allowed-users [ user ];
    "guest: github PAT secret mode is 0400" = eq "PAT mode" (patMode g) "0400";
    "guest: /persist does not persist linger, docker, containers, tailscale, flatpak, snapper" =
      yes "guest persists ${toString (lib.filter (d: builtins.elem d (persistDirs g)) excludedDirs)}" (lib.all (d: !(builtins.elem d (persistDirs g))) excludedDirs);
    "guest: flatpak install, nh clean, snapper and autotrash units are gone" =
      yes "guest still has units ${toString (lib.filter (n: g.systemd.services ? ${n} || g.systemd.timers ? ${n}) offUnits)}" (lib.all (n: !(g.systemd.services ? ${n}) && !(g.systemd.timers ? ${n})) offUnits);
    "guest: openlogi and thunderbird modules are off" =
      eq "openlogi/thunderbird" [ g.myconfig.programs.openlogi.enable g.myconfig.programs.thunderbird.enable ] [ false false ];
    "guest: extraGroups are audio and video only" = eq "extraGroups" (lib.sort lib.lessThan g.users.users.guest.extraGroups) [ "audio" "video" ];
    "guest: no zenity in systemPackages" = yes "zenity installed system-wide" (!(builtins.elem "zenity" (pkgNames g.environment.systemPackages)));
    "guest: no guest-welcome XDG autostart entry" = yes "guest-welcome.desktop still present" (!(g.environment.etc ? "xdg/autostart/guest-welcome.desktop"));
    "guest: labwc autostart link targets a store file" = yes "rule=${builtins.toJSON autostartRule}" (lib.hasPrefix "L+ " autostartRule && inRule " /nix/store/" autostartRule);
    "guest: labwc rc.xml link targets a store file" = yes "rule=${builtins.toJSON rcRule}" (lib.hasPrefix "L+ " rcRule && inRule " /nix/store/" rcRule);
    "guest: labwc config dirs are created owned by guest" =
      yes "dirs missing" (lib.all (d: builtins.elem "d /home/guest/${d} 0700 guest guest -" g.systemd.tmpfiles.rules) [ ".config" ".config/xfce4" ".config/xfce4/labwc" ]);
    "guest: labwc autostart starts guest-session.target and imports env" =
      yes "autostart lacks guest-session.target start or env import" (inRule "start --no-block guest-session.target" autostartText && inRule "dbus-update-activation-environment --systemd WAYLAND_DISPLAY" autostartText);
    "guest: labwc autostart always starts the welcome dialog" = yes "guest-welcome missing" (inRule "guest-welcome" autostartText);
    "guest: guest-session.target binds, wants and precedes graphical-session.target" =
      let t = g.systemd.user.targets.guest-session; in
      eq "guest-session" [ t.bindsTo t.wants t.before ] (lib.genList (_: [ "graphical-session.target" ]) 3);
    "guest: no xdg-desktop-portal Requisite drop-in" = yes "portal drop-in present" (!(g.systemd.user.services ? xdg-desktop-portal && (g.systemd.user.services.xdg-desktop-portal.unitConfig or { }) ? Requisite));
    "guest: login shell is bashInteractive" = eq "guest shell" (g.users.users.guest.shell.pname or "") "bash-interactive";
    "guest: scale autostart (entry + labwc autostart call) follows scale != 1.0" =
      eq "scale wiring" [ (g.environment.etc ? "xdg/autostart/guest-scale.desktop") (inRule "/bin/guest-scale" autostartText) ] [ scaled scaled ];
    "guest: laptop scales to 1.5 on eDP-1" =
      if host == "nixos-laptop" then eq "scale/output" [ guestScale g.myconfig.specializations.guest.scaleOutput ] [ 1.5 "eDP-1" ] else "ok";
    "guest: desktop has no scale entry and no scale call" =
      if host == "nixos-desktop" then yes "scale wiring on desktop" (!(g.environment.etc ? "xdg/autostart/guest-scale.desktop") && !(inRule "/bin/guest-scale" autostartText)) else "ok";
    "guest: haptics rebind entry exists exactly where the host has the unit" =
      eq "haptics entry" (g.environment.etc ? "xdg/autostart/guest-haptics-rebind.desktop") hapticsHost;
    "control: autostart text reader sees the script (not empty)" = yes "empty autostart text" (autostartText != "");
    "guest: autoLogin enabled for guest" = eq "autoLogin" [ g.services.displayManager.autoLogin.enable g.services.displayManager.autoLogin.user ] [ true "guest" ];
    "guest: autoLogin user exists in users.users" = yes "autoLogin user missing" (g.users.users ? ${g.services.displayManager.autoLogin.user});
    "guest: defaultSession == xfce-wayland on every host" = eq "defaultSession" g.services.displayManager.defaultSession expectedSession;
    "guest: xfce desktop manager enabled" = eq "xfce" g.services.xserver.desktopManager.xfce.enable true;
    "guest: xfce Wayland session enabled" = eq "enableWaylandSession" g.services.xserver.desktopManager.xfce.enableWaylandSession true;
    "guest: not in wheel" = yes "guest has wheel" (!(builtins.elem "wheel" g.users.users.guest.extraGroups));
    "guest: AccountsService rule has escaped \\n (no real newline)" =
      yes "rule=${builtins.toJSON tmpRule}" (inRule "[User]\\nSession=${expectedSession}\\n" tmpRule && !(inRule "\n" tmpRule));
    "guest: AccountsService session matches defaultSession" =
      yes "session mismatch" (inRule "Session=${g.services.displayManager.defaultSession}\\n" tmpRule);
    "guest: /home/.hidden in the spec omits guest and the base lists it" =
      let
        hl = r: lib.splitString "\\n" (lib.last (lib.splitString " - " r));
        sr = lib.filter (lib.hasPrefix "f+ /home/.hidden ") g.systemd.tmpfiles.rules;
        br = lib.filter (lib.hasPrefix "f+ /home/.hidden ") base.systemd.tmpfiles.rules;
      in
      yes "spec ${builtins.toJSON sr} base ${builtins.toJSON br}"
        (!(lib.any (r: lib.elem "guest" (hl r)) sr) && lib.length br == 1 && lib.elem "guest" (hl (lib.head br)));
    "guest: stylix disabled" = eq "stylix" g.myconfig.stylix.enable false;
    "guest: bluetooth disabled" = eq "bluetooth" g.myconfig.bluetooth.enable false;
    "guest: tags contain guest" = yes "tags" (builtins.elem "guest" g.system.nixos.tags);
    "control: base config has no guest user" = yes "guest leaked into base" (!(base.users.users ? guest));
  } // lib.listToAttrs (map
    (d: lib.nameValuePair "guest: myconfig.programs.${d} disabled" (eq d g.myconfig.programs.${d}.enable false))
    des)
  // lib.listToAttrs (map
    (p: lib.nameValuePair "guest: myconfig.krit.${lib.concatStringsSep "." p} disabled" (eq (lib.concatStringsSep "." p) (kritEnable g p) false))
    kritOffPaths);

  stChecks = sysctlChecks // {
    "secure-travel: root hashedPassword == !" = eq "root pw" s.users.users.root.hashedPassword "!";
    "secure-travel: root hashedPasswordFile == null" = eq "root pwfile" s.users.users.root.hashedPasswordFile null;
    "secure-travel: firewall enabled" = eq "firewall" s.networking.firewall.enable true;
    "secure-travel: firewall allowedTCPPorts == []" = eq "tcp" s.networking.firewall.allowedTCPPorts [ ];
    "secure-travel: firewall allowedUDPPorts == []" = eq "udp" s.networking.firewall.allowedUDPPorts [ ];
    "secure-travel: logRefusedPackets" = eq "logRefusedPackets" s.networking.firewall.logRefusedPackets true;
    "secure-travel: NM wifi macAddress random" = eq "wifi mac" s.networking.networkmanager.wifi.macAddress "random";
    "secure-travel: NM ethernet macAddress random" = eq "eth mac" s.networking.networkmanager.ethernet.macAddress "random";
    "secure-travel: resolved DNSOverTLS opportunistic" = eq "DoT" s.services.resolved.settings.Resolve.DNSOverTLS "opportunistic";
    "secure-travel: tor-browser installed (x86_64)" = if isX86 then yes "tor-browser missing" hasTor else "ok";
    "secure-travel: trayscale in krit home.packages" = yes "trayscale missing" hasTrayscale;
    "secure-travel: no NM dispatcher scripts" = eq "dispatcher count" (builtins.length s.networking.networkmanager.dispatcherScripts) 0;
    "secure-travel: myconfig.services.tailscale.enable == true" = eq "myconfig tailscale" s.myconfig.services.tailscale.enable true;
    "secure-travel: services.tailscale.enable == true" = eq "services.tailscale.enable" s.services.tailscale.enable true;
    "secure-travel: tailscale openFirewall == false" = eq "openFirewall" s.services.tailscale.openFirewall false;
    "secure-travel: firewall trustedInterfaces == [ lo ]" = eq "trustedInterfaces" s.networking.firewall.trustedInterfaces [ "lo" ];
    "secure-travel: bluetooth stays enabled" = eq "bluetooth" [ s.hardware.bluetooth.enable s.services.blueman.enable ] [ true true ];
    "secure-travel: bluetooth radio off at boot" = eq "powerOnBoot" s.hardware.bluetooth.powerOnBoot false;
    "secure-travel: exit node warn user service exists" = yes "service secure-travel-exitnode-warn missing" (stUser.services ? secure-travel-exitnode-warn);
    "secure-travel: exit node warn service runs the warn script" =
      yes "ExecStart=${stWarnExec}" (lib.hasInfix "secure-travel-exitnode-warn" stWarnExec);
    "secure-travel: exit node warn timer is 45s then every 2min" =
      eq "timer" (stUser.timers.secure-travel-exitnode-warn.Timer or { }) { OnActiveSec = "45s"; OnUnitActiveSec = "2min"; };
    "secure-travel: exit node warn timer starts with the graphical session" =
      eq "WantedBy" (stUser.timers.secure-travel-exitnode-warn.Install.WantedBy or [ ]) [ "graphical-session.target" ];
    "secure-travel: no proton vpn package" = yes "proton vpn package present: ${builtins.toJSON protonPkgs}" (protonPkgs == [ ]);
    "secure-travel: no protonvpn autostart entry" = yes "autostart entries: ${builtins.toJSON protonAutostart}" (protonAutostart == [ ]);
    "control: proton vpn detector matches vpn names only" = yes "detector wrong" (isProton "proton-vpn-gtk" && isProton "protonvpn.desktop" && isProton "ProtonVPN" && !(isProton "proton-drive") && !(isProton "tor-browser"));
    "control: guest spec autostart detector sees entries" = yes "etc autostart detector finds nothing in guest" (autostartNames g != [ ]);
    "control: base secure-travel has no exit node warn unit" = yes "base already has the warn unit" (!(base.home-manager.users.${user}.systemd.user.services ? secure-travel-exitnode-warn));
    "secure-travel: tailscale0 not a trusted interface" =
      yes "tailscale0 trusted" (!(builtins.elem "tailscale0" s.networking.firewall.trustedInterfaces));
    "secure-travel: gnome is the only DE" =
      eq "DE flags" (map (d: s.myconfig.programs.${d}.enable) des) (map (d: d == "gnome") des);
    "secure-travel: docker disabled" = eq "docker" s.virtualisation.docker.enable false;
    "secure-travel: resolved LLMNR off" = eq "LLMNR" s.services.resolved.settings.Resolve.LLMNR "false";
    "secure-travel: resolved MulticastDNS off" = eq "MulticastDNS" s.services.resolved.settings.Resolve.MulticastDNS "false";
    "secure-travel: resolved has no global ~. routing domain" =
      yes "Domains=${builtins.toJSON s.services.resolved.settings.Resolve.Domains}"
        (!(builtins.elem "~." (let d = s.services.resolved.settings.Resolve.Domains; in if builtins.isList d then d else [ d ])));
    "secure-travel: gnome-remote-desktop disabled" = eq "grd" s.services.gnome.gnome-remote-desktop.enable false;
    "secure-travel: gnome-user-share disabled" = eq "gus" s.services.gnome.gnome-user-share.enable false;
    "secure-travel: myconfig.services.localsend.enable == false" = eq "myconfig localsend" s.myconfig.services.localsend.enable false;
    "secure-travel: programs.localsend.enable == false" = eq "programs.localsend" s.programs.localsend.enable false;
    "secure-travel: tags contain secure-travel" = yes "tags" (builtins.elem "secure-travel" s.system.nixos.tags);
    "control: check helper detects mismatch" = yes "helper broken" (lib.hasPrefix "FAIL" (eq "x" 1 2));
  };

  entChecks = {
    "entertainment: only kde enabled among DEs" =
      eq "DE flags" (map (d: ent.myconfig.programs.${d}.enable) des) (map (d: d == "kde") des);
    "entertainment: tags contain entertainment" = yes "tags" (builtins.elem "entertainment" ent.system.nixos.tags);
  };

  checks =
    {
      "control: guest spec declares guest user (specs are separate evals)" = yes "guest spec missing" (has "guest");
    }
    // specChecks // guestChecks // (lib.optionalAttrs (has "secure-travel") stChecks) // (lib.optionalAttrs (has "entertainment") entChecks);

  safe = v: let t = builtins.tryEval (builtins.deepSeq v v); in if t.success then t.value else "FAIL: eval error";
in
{
  inherit checks;
  results = lib.mapAttrs (_: safe) checks;
}
