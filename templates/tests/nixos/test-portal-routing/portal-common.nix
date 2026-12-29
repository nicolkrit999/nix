# Shared by 01-scenario-portal-routing.nix (real hosts, eval only) and 02-fake-case.nix.
#
# standIn: the portal data of a package that cache.nixos.org cannot serve, rebuilt without a
# compile. Each kind proves at eval time that its stand-in equals what the package installs.
{ lib, pkgs, flake }:
let
  stock = import flake.inputs.nixpkgs { inherit (pkgs.stdenv.hostPlatform) system; inherit (pkgs) config; };

  # Repo overlay that only appends a share/xdg-desktop-portal edit to postFixup
  # (xdg-portal.nix patchPortalPkg): stock output + the same edit.
  postFixupOnly = attr: p:
    let
      base = lib.getAttrFromPath attr stock;
      basePF = base.postFixup or "";
      suffix = lib.removePrefix basePF (p.postFixup or "");
      outRefs = lib.drop 1 (lib.splitString "$out" suffix);
      shareOnly = outRefs != [ ] && lib.all (lib.hasPrefix "/share/xdg-desktop-portal/") outRefs;
    in
    if p.outPath == base.outPath then null else
      assert lib.assertMsg ((p.overrideAttrs (_: { postFixup = base.postFixup or null; })).outPath == base.outPath)
        "stand-in ${p.name}: package differs from stock nixpkgs by more than postFixup";
      assert lib.assertMsg (lib.hasPrefix basePF (p.postFixup or "") && shareOnly)
        "stand-in ${p.name}: the extra postFixup does not only edit $out/share/xdg-desktop-portal";
      pkgs.runCommandLocal "${p.name}-portal-standin" { } ''
        mkdir -p $out/share
        cp -rL --no-preserve=mode ${base}/share/xdg-desktop-portal $out/share/
        ${suffix}
      '';

  # mango (flake input): meson install_data of the two asset files, no install hooks.
  mesonInstallData = files: p:
    let
      meson = builtins.readFile "${p.src}/meson.build";
      lines = [
        "desktop_install_dir = join_paths(prefix, 'share/wayland-sessions')"
        "portal_install_dir = join_paths(prefix, 'share/xdg-desktop-portal')"
      ] ++ map (f: "install_data('assets/${f.file}', install_dir : ${f.dir})") files;
      missing = lib.filter (l: !(lib.hasInfix l meson)) lines;
      hooks = lib.filter (h: lib.hasInfix "share" (p.${h} or "")) [ "postInstall" "postFixup" "preFixup" ];
    in
    assert lib.assertMsg (missing == [ ]) "stand-in ${p.name}: meson.build no longer has: ${lib.concatStringsSep "; " missing}";
    assert lib.assertMsg (hooks == [ ]) "stand-in ${p.name}: install hooks touch share/: ${toString hooks}";
    pkgs.runCommandLocal "${p.name}-portal-standin" { } (lib.concatMapStrings
      (f: ''
        install -Dm644 ${p.src}/assets/${f.file} $out/share/${if f.dir == "portal_install_dir" then "xdg-desktop-portal" else "wayland-sessions"}/${f.file}
      '')
      files);

  # driftwm (flake input, compiled from source): the two portal-relevant files of its postInstall,
  # taken from the package's own src.
  cargoInstallFiles = files: p:
    let
      nix = builtins.readFile "${flake.inputs.driftwm}/nix/package.nix";
      line = f: "install -Dm644 resources/${f} $out/share/${if lib.hasSuffix ".desktop" f then "wayland-sessions" else "xdg-desktop-portal"}/${f}";
      missing = lib.filter (l: !(lib.hasInfix l nix)) (map line files);
      hooks = lib.filter (h: lib.hasInfix "share" (p.${h} or "")) [ "postFixup" "preFixup" ];
    in
    assert lib.assertMsg (missing == [ ]) "stand-in ${p.name}: nix/package.nix no longer has: ${lib.concatStringsSep "; " missing}";
    assert lib.assertMsg (hooks == [ ]) "stand-in ${p.name}: fixup hooks touch share/: ${toString hooks}";
    pkgs.runCommandLocal "${p.name}-portal-standin" { } (lib.concatMapStrings
      (f: ''
        install -Dm644 ${flake.inputs.driftwm}/resources/${f} $out/share/${if lib.hasSuffix ".desktop" f then "wayland-sessions" else "xdg-desktop-portal"}/${f}
      '')
      files);

  # Ryoku sessions (flake input ryoku, nix/modules/ryoku.nix): the real session packages are
  # runCommands that reference the heavy Ryoku compositors. A stand-in keeps what the portal
  # simulation reads (providedSessions and the .desktop file with DesktopNames); the eval
  # asserts the upstream module still declares exactly those. ryoku-mango is left out on purpose:
  # the spec removes it from sessionData (and from the session desktops) with a mkForce.
  ryokuSessionSpec = [
    { id = "ryoku-hyprland"; names = "Hyprland"; }
    { id = "ryoku-niri"; names = "niri"; }
  ];
  ryokuSessions =
    let
      upstream = builtins.readFile "${flake.inputs.ryoku}/nix/modules/ryoku.nix";
      missing = lib.concatMap
        (x: lib.filter (l: !(lib.hasInfix l upstream)) [
          "passthru.providedSessions = [ \"${x.id}\" ];"
          "DesktopNames=${x.names}"
          "${x.id}.desktop"
        ])
        ryokuSessionSpec;
    in
    assert lib.assertMsg (missing == [ ]) "ryoku session stand-ins: nix/modules/ryoku.nix no longer has: ${lib.concatStringsSep "; " missing}";
    map
      (x: (pkgs.runCommandLocal "${x.id}-session-standin" { passthru.providedSessions = [ x.id ]; } ''
        mkdir -p $out/share/wayland-sessions
        printf '[Desktop Entry]\nName=${x.id}\nExec=${x.id}\nType=Application\nDesktopNames=${x.names}\n' > $out/share/wayland-sessions/${x.id}.desktop
      ''))
      ryokuSessionSpec;

  steamSession =
    let
      upstream = builtins.readFile "${flake.inputs.nixpkgs}/nixos/modules/programs/steam.nix";
      needed = "passthru.providedSessions = [ \"steam\" ];";
    in
    assert lib.assertMsg (lib.hasInfix needed upstream) "steam session stand-in: nixpkgs programs/steam.nix no longer declares the steam gamescope session";
    pkgs.runCommandLocal "steam-session-standin" { passthru.providedSessions = [ "steam" ]; } ''
      mkdir -p $out/share/wayland-sessions
      printf '[Desktop Entry]\nName=steam\nExec=steam\nType=Application\n' > $out/share/wayland-sessions/steam.desktop
    '';

  kinds = {
    xdg-desktop-portal-wlr = postFixupOnly [ "xdg-desktop-portal-wlr" ];
    driftwm = cargoInstallFiles [ "driftwm.desktop" "driftwm-portals.conf" ];
    mango = mesonInstallData [
      { file = "mango.desktop"; dir = "desktop_install_dir"; }
      { file = "mango-portals.conf"; dir = "portal_install_dir"; }
    ];
  };

  standIn = p: let n = lib.getName p; in if kinds ? ${n} then kinds.${n} p else null;

  entry = p: {
    name = lib.getName p;
    path = p.outPath;
    priority = p.meta.priority or 5;
    standIn = let s = standIn p; in if s == null then null else s.outPath;
    sessions = p.providedSessions or [ ];
  };
in
{
  inherit stock standIn entry ryokuSessions steamSession;
  names = ps: lib.sort lib.lessThan (lib.unique (map lib.getName ps));
  # entry plus the derivation, fake host only: instantiating every real-host entry costs
  # minutes of eval and the real hosts are never built
  entryDrv = p: entry p // {
    drv = p.drvPath;
    standInDrv = let s = standIn p; in if s == null then null else s.drvPath;
  };
}
