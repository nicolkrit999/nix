let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else toString ../../../..;
  flake = builtins.getFlake "path:${flakeRoot}";
  lib = flake.inputs.nixpkgs.lib;

  desktop = flake.nixosConfigurations.nixos-desktop.config;
  laptop = flake.nixosConfigurations.nixos-laptop.config;
  homeSpec = laptop.specialisation.home.configuration;

  toNum = x: if builtins.isString x then (builtins.fromJSON x) + 0.0 else x + 0.0;
  round = x: builtins.floor (toNum x + 0.5);
  orNull = a: n: a.${n} or null;
  numEq = a: b: a != null && b != null && toNum a == toNum b;
  chk = errs: if errs == [ ] then "ok" else "FAIL: ${lib.concatStringsSep "; " errs}";

  fromHypr = list:
    builtins.listToAttrs (map
      (m:
        let
          mm = builtins.match "([0-9]+)x([0-9]+)@([0-9.]+)" (m.mode or "");
          pos = builtins.match "(-?[0-9]+)x(-?[0-9]+)" (m.position or "");
        in
        {
          name = lib.removePrefix "desc:" m.output;
          value = {
            w = if mm == null then null else toNum (builtins.elemAt mm 0);
            h = if mm == null then null else toNum (builtins.elemAt mm 1);
            r = if mm == null then null else round (builtins.elemAt mm 2);
            scale = if builtins.isString (m.scale or null) then null else orNull m "scale";
            x = if pos == null then null else toNum (builtins.elemAt pos 0);
            y = if pos == null then null else toNum (builtins.elemAt pos 1);
            rot = (m.transform or 0) * 90;
            off = (m.mirror or null) != null || (m.disabled or false);
          };
        })
      (lib.filter (m: (m.output or "") != "") list));

  fromMango = list:
    builtins.listToAttrs (map
      (str:
        let
          kv = builtins.listToAttrs (map
            (f:
              let p = lib.splitString ":" f; in
              { name = builtins.head p; value = lib.concatStringsSep ":" (builtins.tail p); })
            (lib.splitString "," str));
          num = k: if kv ? ${k} then toNum kv.${k} else null;
        in
        {
          name = lib.removeSuffix "$" (lib.removePrefix "^" kv.name);
          value = {
            w = num "width";
            h = num "height";
            r = if kv ? refresh then round kv.refresh else null;
            scale = num "scale";
            x = num "x";
            y = num "y";
            rot = if kv ? rr then (builtins.fromJSON kv.rr) * 90 else 0;
            off = (kv.disable or "0") == "1";
          };
        })
      list);

  fromNiri = outs:
    lib.mapAttrs
      (_: o: {
        w = if o ? mode then toNum o.mode.width else null;
        h = if o ? mode then toNum o.mode.height else null;
        r = if o ? mode then round o.mode.refresh else null;
        scale = o.scale or null;
        x = if o ? position then toNum o.position.x else null;
        y = if o ? position then toNum o.position.y else null;
        rot = o.transform.rotation or 0;
        off = !(o.enable or true);
      })
      outs;

  fromDriftwm = cfg:
    builtins.listToAttrs (map
      (o:
        let mm = builtins.match "([0-9]+)x([0-9]+)@([0-9.]+)" (o.mode or ""); in
        {
          inherit (o) name;
          value = {
            w = if mm == null then null else toNum (builtins.elemAt mm 0);
            h = if mm == null then null else toNum (builtins.elemAt mm 1);
            r = if mm == null then null else round (builtins.elemAt mm 2);
            scale = o.scale or null;
            x = if o ? position then toNum (builtins.elemAt o.position 0) else null;
            y = if o ? position then toNum (builtins.elemAt o.position 1) else null;
            rot = if (o.transform or "normal") == "normal" then 0 else builtins.fromJSON o.transform;
            off = lib.elem o.name cfg.disabledOutputs;
          };
        })
      cfg.outputs);

  hasOut = srcs: n: lib.all (s: s.data ? ${n}) srcs;

  compareField = names: srcs: label: get: eq:
    lib.concatMap
      (n:
        let
          vals = map (s: { inherit (s) tag; v = get s.data.${n}; }) srcs;
          first = builtins.head vals;
        in
        lib.optional (!(lib.all (x: eq first.v x.v) vals))
          "${n} ${label}: ${lib.concatStringsSep " vs " (map (x: "${x.tag}=${toString x.v}") vals)}")
      (lib.filter (hasOut srcs) names);

  bothSet = a: b: a != null && b != null && a == b;

  presence = names: srcs:
    lib.concatMap
      (n:
        lib.concatMap
          (s: lib.optional (!(s.data ? ${n})) "${n} missing in ${s.tag}")
          srcs)
      names;

  activeNames = names: srcs: lib.filter (n: hasOut srcs n && lib.all (s: !s.data.${n}.off) srcs) names;

  allChecks = names: srcs: {
    presence = presence names srcs;
    width = compareField (activeNames names srcs) srcs "width" (o: o.w) bothSet;
    height = compareField (activeNames names srcs) srcs "height" (o: o.h) bothSet;
    refresh = compareField (activeNames names srcs) srcs "refresh" (o: o.r) bothSet;
    scale = compareField (activeNames names srcs) srcs "scale" (o: o.scale) numEq;
    rotation = compareField names srcs "rotation" (o: o.rot) (a: b: a == b);
    position =
      compareField (if lib.length (activeNames names srcs) < 2 then [ ] else activeNames names srcs) srcs "position"
        (o: "${toString o.x},${toString o.y}")
        (a: b: a == b && a != ",");
  };

  dHypr = { tag = "hyprland"; data = fromHypr desktop.myconfig.programs.hyprland.monitors; };
  dMango = { tag = "mango"; data = fromMango desktop.myconfig.programs.mango.monitors; };
  dNiri = { tag = "niri"; data = fromNiri desktop.myconfig.programs.niri.outputs; };
  dDrift = { tag = "driftwm"; data = fromDriftwm desktop.myconfig.programs.driftwm; };
  dSrcs = [ dHypr dMango dNiri dDrift ];
  dNames = [ "DP-1" "DP-2" "HDMI-A-1" ];
  dRes = allChecks dNames dSrcs;

  lHypr = { tag = "hyprland"; data = fromHypr laptop.myconfig.programs.hyprland.monitors; };
  lMango = { tag = "mango"; data = fromMango laptop.myconfig.programs.mango.monitors; };
  lNiri = { tag = "niri"; data = fromNiri laptop.myconfig.programs.niri.outputs; };
  lDrift = { tag = "driftwm"; data = fromDriftwm laptop.myconfig.programs.driftwm; };
  lSrcs = [ lHypr lMango lNiri lDrift ];

  driftRefs = cfg:
    let
      names = map (o: o.name) cfg.outputs;
      on = lib.subtractLists cfg.disabledOutputs names;
    in
    map (n: "disabledOutputs ${n} is not a declared output") (lib.subtractLists names cfg.disabledOutputs)
    ++ map (n: "startupCameras output ${n} is not an enabled declared output") (lib.subtractLists on (map (x: x.output) cfg.startupCameras));
  lRes = allChecks [ "eDP-1" ] lSrcs;

  synthDrift = {
    outputs = [
      { name = "A-1"; mode = "3840x2160@240"; position = [ 0 0 ]; scale = 1.5; transform = "90"; }
      { name = "A-2"; mode = "1920x1080@60"; position = [ 2160 0 ]; scale = 1.0; }
    ];
    disabledOutputs = [ "A-2" ];
    startupCameras = [{ output = "A-1"; x = 0; y = 0; }];
  };
  synthData = fromDriftwm synthDrift;
  synthRotation = data: (allChecks [ "A-1" ] [{ tag = "a"; data = synthData; } { tag = "b"; inherit data; }]).rotation;

  sHyprRaw = homeSpec.myconfig.programs.hyprland.monitors;
  sHypr = { tag = "hyprland"; data = fromHypr sHyprRaw; };
  sNiri = { tag = "niri"; data = fromNiri homeSpec.myconfig.programs.niri.outputs; };
  sNames = builtins.attrNames sHypr.data;
  sRes = allChecks sNames [ sHypr sNiri ];
  sDeclared = sNames;
  sDescNames = map (m: lib.removePrefix "desc:" m.output) (lib.filter (m: lib.hasPrefix "desc:" (m.output or "")) sHyprRaw);

  mutate = f: srcs: map (s: if s.tag == "niri" then s // { data = lib.mapAttrs (_: f) s.data; } else s) srcs;
  controlOf = f: allChecks dNames (mutate f dSrcs);
  nonEmpty = l: l != [ ];

  login = homeSpec.services.logind.settings.Login;

  undeclaredTargets = walls:
    lib.subtractLists (sDeclared ++ [ "*" ]) (map (w: lib.removePrefix "desc:" w.targetMonitor) walls);

  deskMonitors = lib.filter (m: m ? output && !(lib.elem (m.serial or "") [ "" "0" ])) desktop.myconfig.programs.gnome.monitors;
  connectors = map (m: m.output) deskMonitors;
  toConnector = name:
    let
      bare = lib.removePrefix "desc:" name;
      described = lib.filter (d: d == bare || lib.hasPrefix bare (lib.toLower d)) sDescNames;
      hits = lib.filter (m: described != [ ] && lib.hasSuffix m.serial (builtins.head described)) deskMonitors;
    in
    if lib.length described == 1 && lib.length hits == 1 then (builtins.head hits).output else name;

  byConnector = key: rename: list:
    builtins.listToAttrs (map (e: { name = rename e.${key}; value = removeAttrs e [ key ]; }) list);
  differs = what: want: got:
    lib.optional (connectors == [ ]) "no desktop monitor with a serial to mirror"
    ++ map (c: "${what} ${c} differs from the desktop")
      (lib.filter (c: !(want ? ${c} && got ? ${c} && want.${c} == got.${c})) connectors);
  mirrorOf = what: key: get: home:
    differs what (byConnector key lib.id (get desktop.myconfig.programs)) (byConnector key toConnector home);

  mirrors = {
    hyprland = mirrorOf "hyprland" "output" (p: p.hyprland.monitors);
    niri = outs: differs "niri" desktop.myconfig.programs.niri.outputs
      (lib.mapAttrs' (n: lib.nameValuePair (toConnector n)) outs);
    kde = mirrorOf "kde" "output" (p: p.kde.monitors);
    driftwm = mirrorOf "driftwm" "name" (p: p.driftwm.outputs);
    workspaces = ws:
      let
        want = desktop.myconfig.programs.hyprland.monitorWorkspaces;
        got = map (w: w // { monitor = toConnector w.monitor; }) ws;
      in
      lib.optional (want == [ ] || got != want) "monitorWorkspaces differ from the desktop";
    wallpapers = walls:
      let
        want = byConnector "targetMonitor" lib.id desktop.myconfig.constants.wallpapers;
        got = byConnector "targetMonitor" toConnector (lib.filter (w: w.targetMonitor != "eDP-1") walls);
        own = lib.filter (w: w.targetMonitor == "eDP-1");
      in
      lib.optional (want == { } || got != want) "wallpapers differ from the desktop's"
      ++ lib.optional (own walls == [ ] || own walls != own laptop.myconfig.constants.wallpapers) "eDP-1 wallpaper is not the laptop's own";
  };

  homeValues = {
    hyprland = sHyprRaw;
    niri = homeSpec.myconfig.programs.niri.outputs;
    kde = homeSpec.myconfig.programs.kde.monitors;
    driftwm = homeSpec.myconfig.programs.driftwm.outputs;
    workspaces = homeSpec.myconfig.programs.hyprland.monitorWorkspaces;
    wallpapers = homeSpec.myconfig.constants.wallpapers;
  };

  bumpFirst = f: l: [ (f (builtins.head l)) ] ++ builtins.tail l;
  drifted = {
    hyprland = bumpFirst (m: m // { scale = 9.0; }) homeValues.hyprland;
    niri = lib.mapAttrs (_: o: o // { scale = 9.0; }) homeValues.niri;
    kde = bumpFirst (m: m // { x = 9; }) homeValues.kde;
    driftwm = bumpFirst (o: o // { scale = 9.0; }) homeValues.driftwm;
    workspaces = bumpFirst (w: w // { workspace = "99"; }) homeValues.workspaces;
    wallpapers = bumpFirst (w: w // { wallpaperSHA256 = "drift"; }) homeValues.wallpapers;
  };

  edpOn = cfg:
    let
      p = cfg.myconfig.programs;
      entry = key: list: lib.findFirst (e: e.${key} == "eDP-1") { } list;
    in
    lib.attrNames (lib.filterAttrs (_: off: !off) {
      hyprland = (entry "output" p.hyprland.monitors).disabled or false;
      niri = (p.niri.outputs."eDP-1".enable or true) == false;
      kde = (entry "output" p.kde.monitors).enable or true == false;
      driftwm = entry "name" p.driftwm.outputs != { } && lib.elem "eDP-1" p.driftwm.disabledOutputs;
    });
in
{
  check-desktop-presence = chk dRes.presence;
  check-desktop-width = chk dRes.width;
  check-desktop-height = chk dRes.height;
  check-desktop-refresh = chk dRes.refresh;
  check-desktop-scale = chk dRes.scale;
  check-desktop-rotation = chk dRes.rotation;
  check-desktop-position = chk dRes.position;
  check-desktop-hdmi-off =
    chk (map (s: "HDMI-A-1 is not disabled/mirrored in ${s.tag}") (lib.filter (s: !(s.data.HDMI-A-1.off or false)) dSrcs));
  check-laptop-presence = chk lRes.presence;
  check-laptop-mode = chk (lRes.width ++ lRes.height ++ lRes.refresh);
  check-laptop-scale = chk lRes.scale;
  check-laptop-position = chk lRes.position;
  check-laptop-no-rotation = chk lRes.rotation;

  check-driftwm-output-refs =
    chk (driftRefs desktop.myconfig.programs.driftwm ++ driftRefs laptop.myconfig.programs.driftwm);
  check-control-driftwm-output-refs-bite =
    chk (lib.optional (driftRefs synthDrift != [ ]) "a clean synthetic driftwm config is flagged"
      ++ lib.optional (lib.length (driftRefs (synthDrift // { disabledOutputs = [ "A-1" "A-9" ]; })) != 2) "unknown disabled output or camera on a disabled output not flagged");
  check-control-driftwm-rotation-bites =
    chk (lib.optional (synthData.A-1.rot != 90 || synthRotation synthData != [ ]) "driftwm transform is not read as degrees"
      ++ lib.optional (synthRotation (fromDriftwm (synthDrift // { outputs = map (o: removeAttrs o [ "transform" ]) synthDrift.outputs; })) == [ ]) "rotation comparison did not flag an unrotated driftwm output");
  check-home-spec-covered =
    chk (lib.optional (sDescNames == [ ]) "no desc: monitors in the home specialisation" ++ lib.optional (!(lib.all (n: sNiri.data ? ${n}) sDescNames)) "a desc: monitor has no niri output with the same make/model/serial");
  check-home-spec-mode = chk (sRes.width ++ sRes.height ++ sRes.refresh);
  check-home-spec-scale = chk sRes.scale;
  check-home-spec-rotation = chk sRes.rotation;
  check-home-spec-position = chk sRes.position;
  check-home-spec-niri-no-extras =
    chk (map (n: "niri output ${n} has no hyprland monitor") (lib.filter (n: !(sHypr.data ? ${n})) (builtins.attrNames sNiri.data)));
  check-home-spec-workspace-monitors =
    let
      ms = map (w: lib.removePrefix "desc:" w.monitor) homeSpec.myconfig.programs.hyprland.monitorWorkspaces;
    in
    chk (lib.optional (ms == [ ]) "no monitorWorkspaces" ++ map (m: "monitorWorkspaces monitor ${m} is not a declared output") (lib.filter (m: !(lib.elem m sDeclared)) ms));
  check-home-spec-wallpaper-targets =
    chk (lib.optional (homeValues.wallpapers == [ ]) "no wallpapers"
      ++ map (m: "wallpaper targetMonitor ${m} is not a declared output") (undeclaredTargets homeValues.wallpapers));
  check-control-home-spec-wallpaper-targets-bite =
    chk (lib.optional (undeclaredTargets (homeValues.wallpapers ++ [{ targetMonitor = "desc:Bogus 1"; }]) != [ "Bogus 1" ]) "an undeclared wallpaper target is not flagged");
  check-home-spec-edp-off =
    chk (map (s: "eDP-1 is not disabled in ${s}") (edpOn homeSpec));
  check-control-home-spec-edp-off-bites =
    chk (map (s: "the enabled eDP-1 of the laptop base is not flagged in ${s}") (lib.subtractLists (edpOn laptop) [ "hyprland" "niri" "kde" "driftwm" ]));
  check-home-spec-mirrors-desktop =
    chk (lib.concatLists (lib.mapAttrsToList (n: f: f homeValues.${n}) mirrors));
  check-control-home-spec-mirror-bites =
    chk (map (n: "drift in ${n} is not flagged") (lib.filter (n: mirrors.${n} drifted.${n} == [ ]) (lib.attrNames mirrors)));
  check-home-spec-lid-ignore =
    chk (map (k: "${k} is not ignore") (lib.filter (k: (login.${k} or null) != "ignore") [ "HandleLidSwitch" "HandleLidSwitchExternalPower" "HandleLidSwitchDocked" ]));
  check-control-scale-bites =
    chk (lib.optional (!(nonEmpty (controlOf (o: o // { scale = 2.0; })).scale)) "scale comparison did not flag a mutated niri scale");
  check-control-refresh-bites =
    chk (lib.optional (!(nonEmpty (controlOf (o: o // { r = 61; })).refresh)) "refresh comparison did not flag a mutated niri refresh");
  check-control-position-bites =
    chk (lib.optional (!(nonEmpty (controlOf (o: o // { x = 7.0; off = false; })).position)) "position comparison did not flag a mutated niri position");
  check-control-rotation-bites =
    chk (lib.optional (!(nonEmpty (controlOf (o: o // { rot = 0; })).rotation)) "rotation comparison did not flag a mutated niri rotation");
  check-control-position-skips-disabled =
    chk (lib.optional (lib.any (e: lib.hasPrefix "HDMI-A-1" e) (controlOf (o: o // { x = 99999.0; })).position) "disabled/mirrored HDMI-A-1 is wrongly part of the position comparison");
}
