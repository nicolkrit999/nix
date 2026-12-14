let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  lib = flake.inputs.nixpkgs.lib;

  fx = import ../../lib/fixture-host.nix flake;
  hmOf = c: c.home-manager.users.${c.myconfig.constants.user};
  mk = lib.mkForce;

  wmsOn = {
    myconfig.programs.hyprland.enable = mk true;
    myconfig.programs.niri.enable = mk true;
    myconfig.programs.mango.enable = mk true;
  };
  widgetsOn = {
    myconfig.services.swaync.enable = mk true;
    myconfig.services.coffee.enable = mk true;
    myconfig.services.airplane.enable = mk true;
  };
  layout = { us = "EN"; ch = "CH"; };
  options = {
    myconfig.programs.waybar-hyprland = {
      waybarLayout = mk layout;
      keyboardName = mk "test-keyboard";
      waybarWorkspaceIcons = mk { "1" = "a"; "2" = "b"; };
    };
    myconfig.programs.waybar-niri.waybarLayout = mk layout;
    myconfig.programs.mango.monitors = mk [
      "name:^DP-1$,width:3840,height:2160,refresh:240,x:1440,y:560,scale:1.5"
      "name:^DP-2$,width:3840,height:2160,refresh:144,x:0,y:0,scale:1.5,rr:1"
    ];
  };
  full = fx.mkNixos [ wmsOn widgetsOn options ];
  bare = fx.mkNixos [ wmsOn options ];
  noMango = fx.mkNixos [ wmsOn options { myconfig.programs.mango.enable = lib.mkOverride 10 false; } ];
  noMonitors = fx.mkNixos [ wmsOn widgetsOn options { myconfig.programs.mango.monitors = lib.mkOverride 10 [ ]; } ];

  variants = {
    fixture-full = full.config;
    fixture-bare = bare.config;
    fixture-no-mango = noMango.config;
    fixture-mango-no-monitors = noMonitors.config;
  };

  has = lib.hasInfix;
  chk = cond: msg: if cond then "ok" else "FAIL: ${msg}";
  allOk = bad: msg: chk (bad == [ ]) "${msg}: ${lib.concatStringsSep ", " bad}";

  wms = [ "hyprland" "mango" "niri" ];
  cfgKey = wm: "waybar-${wm}/config";
  cssKey = wm: "waybar-${wm}/style.css";
  textOf = c: key: let f = (hmOf c).xdg.configFile; in if f ? ${key} then builtins.unsafeDiscardStringContext f.${key}.text else null;
  barsOf = c: wm:
    let t = textOf c (cfgKey wm);
    in if t == null then null else
    let j = builtins.fromJSON t; in if builtins.isList j then j else [ j ];
  svcOf = c: wm: (hmOf c).systemd.user.services."waybar-${wm}" or null;

  modulesOf = bar: lib.concatMap (k: bar.${k} or [ ]) [ "modules-left" "modules-center" "modules-right" ];
  undefinedModules = bar: lib.filter (m: !(bar ? ${m})) (modulesOf bar);

  shellKeys = [ "exec" "on-click" "on-click-right" "on-click-middle" ];
  snippetsOf = prefix: bars:
    lib.listToAttrs (lib.concatLists (lib.imap0
      (i: bar:
        lib.concatLists (lib.mapAttrsToList
          (m: v:
            if builtins.isAttrs v
            then
              lib.concatMap
                (k:
                  lib.optional (builtins.isString (v.${k} or null))
                    { name = "${prefix}/bar${toString i}/${m}.${k}"; value = v.${k}; })
                shellKeys
            else [ ])
          bar))
      bars));

  monitorNames = strs: map
    (s: lib.removeSuffix "$" (lib.removePrefix "^" (lib.removePrefix "name:" (lib.head (lib.splitString "," s)))))
    strs;

  colorLines = css: lib.filter builtins.isString (builtins.split "@define-color base0[0-9A-F] #[0-9a-fA-F]{6};" css);
  hexKeys = [ "00" "01" "02" "03" "04" "05" "06" "07" "08" "09" "0A" "0B" "0C" "0D" "0E" "0F" ];

  swayncOn = c: c.myconfig.services.swaync.enable or false;
  coffeeOn = c: c.myconfig.services.coffee.enable or false;
  toggleCmd = c: "${builtins.unsafeDiscardStringContext c.myconfig.services.coffee.togglePackage.outPath}/bin/coffee-toggle";
  toggleInstalled = c: lib.any (p: (p.outPath or null) == c.myconfig.services.coffee.togglePackage.outPath) (hmOf c).home.packages;
  airplaneOn = c: c.myconfig.services.airplane.enable or false;
  airplaneBin = c: "${builtins.unsafeDiscardStringContext c.myconfig.services.airplane.package.outPath}/bin/airplane";
  airplaneInstalled = c: lib.any (p: (p.outPath or null) == c.myconfig.services.airplane.package.outPath) (hmOf c).home.packages;
  airplaneSrc = builtins.readFile ../../../../modules/nixos/services/airplane/airplane.sh;
  scriptSignal = text:
    let l = lib.filter (lib.hasPrefix "AIRPLANE_SIGNAL=") (lib.splitString "\n" text);
    in if l == [ ] then null else lib.toInt (lib.removePrefix "AIRPLANE_SIGNAL=" (lib.head l));
  scriptModes = text: lib.filter (m: has "echo ${m}\n" (text + "\n")) [ "online" "wifi-off" "airplane" ];
  offShown = exec:
    let offLines = lib.filter (has ''"class":"off"'') (lib.splitString "\n" exec);
    in offLines != [ ] && lib.all (l: has ''"text":"%s"'' l && builtins.match ''.*"<span color='#[0-9a-f]{6}'>[^<]+</span>".*'' l != null) offLines;
  after = k: mods: let i = lib.lists.findFirstIndex (m: m == k) null mods; in if i == null || i + 1 >= lib.length mods then null else lib.elemAt mods (i + 1);
  afterBattery = after "battery";

  barCommon = c: wm: bars:
    let
      svc = svcOf c wm;
      css = textOf c (cssKey wm);
      colors = (hmOf c).lib.stylix.colors.withHashtag;
      missingColors = lib.filter (k: !(has "@define-color base${k} ${colors."base${k}"};" css)) hexKeys;
      exec = lib.toList svc.Service.ExecStart;
      bar0 = lib.head bars;
      notifPresent = lib.elem "custom/notification" bar0.modules-right;
      coffeePresent = lib.elem "custom/coffee" bar0.modules-right;
      coffee = bar0."custom/coffee" or { };
      airplanePresent = lib.elem "custom/airplane" bar0.modules-right;
      airplane = bar0."custom/airplane" or { };
      otherSignals = lib.concatMap (m: lib.optional (builtins.isAttrs bar0.${m} && bar0.${m} ? signal) bar0.${m}.signal) (lib.filter (m: m != "custom/airplane") (modulesOf bar0));
    in
    {
      "${wm}: config is non-empty JSON" = chk (bars != [ ] && lib.all (b: b ? layer && b ? modules-right) bars) "no bar with layer/modules-right";
      "${wm}: every listed module is defined" = allOk (lib.concatMap undefinedModules bars) "undefined modules";
      "${wm}: custom/notification iff swaync enabled" = chk (notifPresent == swayncOn c && (!notifPresent || bar0 ? "custom/notification")) "notification module ${toString notifPresent} vs swaync ${toString (swayncOn c)}";
      "${wm}: custom/coffee iff coffee enabled, right after custom/mic" = chk (coffeePresent == coffeeOn c && (!coffeePresent || after "custom/mic" bar0.modules-right == "custom/coffee")) "coffee module ${toString coffeePresent} vs coffee ${toString (coffeeOn c)}, after mic: ${toString (after "custom/mic" bar0.modules-right)}";
      "${wm}: custom/coffee refreshes on signal 8 and tests coffee.service" = chk (!coffeePresent || (coffee.signal or null == 8 && coffee.return-type or "" == "json" && has "is-active --quiet coffee.service" (coffee.exec or ""))) "signal ${toString (coffee.signal or "none")}, return-type ${coffee.return-type or "none"}";
      "${wm}: custom/coffee left-click runs the installed coffee-toggle by store path, no right-click" = chk (!coffeePresent || (coffee.on-click or "" == toggleCmd c && toggleInstalled c && !(coffee ? on-click-right) && !(coffee ? on-click-middle))) "on-click ${coffee.on-click or "none"} vs ${toggleCmd c}, installed ${toString (toggleInstalled c)}";
      "${wm}: custom/coffee is always shown (off prints class off with a glyph) and re-polls every <= 10 s" = chk (!coffeePresent || (offShown (coffee.exec or "") && (coffee.interval or 0) > 0 && coffee.interval <= 10)) "interval ${toString (coffee.interval or "none")}, off branch shown ${toString (offShown (coffee.exec or ""))}";
      "${wm}: custom/airplane iff airplane enabled, right after battery" = chk (airplanePresent == airplaneOn c && (!airplanePresent || afterBattery bar0.modules-right == "custom/airplane")) "airplane module ${toString airplanePresent} vs airplane ${toString (airplaneOn c)}";
      "${wm}: custom/airplane signal equals the script's RTMIN signal and is unique on the bar" = chk (!airplanePresent || (airplane.signal or null == scriptSignal airplaneSrc && scriptSignal airplaneSrc != null && !(lib.elem airplane.signal otherSignals) && airplane.return-type or "" == "json" && (airplane.interval or 0) > 0)) "signal ${toString (airplane.signal or "none")}, script ${toString (scriptSignal airplaneSrc)}, others ${toString otherSignals}";
      "${wm}: custom/airplane exec/left/right click run the installed airplane by store path (status/toggle/pick)" = chk (!airplanePresent || (airplane.exec or "" == "${airplaneBin c} status" && airplane.on-click or "" == "${airplaneBin c} toggle" && airplane.on-click-right or "" == "${airplaneBin c} pick" && airplaneInstalled c)) "exec ${airplane.exec or "none"}, on-click ${airplane.on-click or "none"}, right ${airplane.on-click-right or "none"}, installed ${toString (airplaneInstalled c)}";
      "${wm}: custom/airplane format-icons cover exactly the alt values the script prints" = chk (!airplanePresent || (lib.sort (a: b: a < b) (builtins.attrNames (airplane.format-icons or { })) == lib.sort (a: b: a < b) (scriptModes airplaneSrc) && scriptModes airplaneSrc != [ ])) "icons ${toString (builtins.attrNames (airplane.format-icons or { }))}, script modes ${toString (scriptModes airplaneSrc)}";
      "${wm}: style.css pill list styles #custom-airplane" = chk (!airplanePresent || has "#custom-airplane" css) "no #custom-airplane rule in style.css";
      "${wm}: style.css has 16 palette defines" = chk (lib.length (lib.filter (x: x != "") (colorLines css)) == 16 && missingColors == [ ]) "missing/mismatched palette: ${toString missingColors}";
      "${wm}: style.css has rules beyond the defines" = chk (lib.stringLength css > 1500) "style.css suspiciously short";
      "${wm}: ExecStart points at the generated config and css" = chk (svc != null && has "-c %h/.config/waybar-${wm}/config" (toString exec) && has "-s %h/.config/waybar-${wm}/style.css" (toString exec)) "ExecStart: ${toString exec}";
    };

  hyprlandChecks = c:
    let
      bars = barsOf c "hyprland";
      bar = lib.head bars;
      opts = c.myconfig.programs.waybar-hyprland;
      lang = bar."hyprland/language";
      svc = svcOf c "hyprland";
      icons = bar."hyprland/workspaces".format-icons;
      iconsMissing = lib.filter (k: (icons.${k} or null) != opts.waybarWorkspaceIcons.${k}) (builtins.attrNames opts.waybarWorkspaceIcons);
      layoutMissing = lib.filter (k: (lang.${k} or null) != opts.waybarLayout.${k}) (builtins.attrNames opts.waybarLayout);
    in
    barCommon c "hyprland" bars // {
      "hyprland: single bar" = chk (builtins.length bars == 1) "expected one bar, got ${toString (builtins.length bars)}";
      "hyprland: language on-click uses hyprctl switchxkblayout" = chk (has "hyprctl switchxkblayout " (lang.on-click or "")) "on-click: ${lang.on-click or "<none>"}";
      "hyprland: switchxkblayout targets the configured keyboard" =
        chk (lang.on-click == (if opts.keyboardName != "" then "hyprctl switchxkblayout ${opts.keyboardName} next" else "hyprctl switchxkblayout all next") && (opts.keyboardName == "" || (lang.keyboard-name or "") == opts.keyboardName)) "on-click ${lang.on-click}, keyboard-name ${lang.keyboard-name or "<none>"}, option ${opts.keyboardName}";
      "hyprland: no legacy hyprctl dispatch in config" = chk (!(has "hyprctl dispatch" (textOf c (cfgKey "hyprland")))) "config contains legacy hyprctl dispatch";
      "hyprland: waybarLayout override wins in hyprland/language" = chk (layoutMissing == [ ]) "not applied: ${toString layoutMissing}";
      "hyprland: waybarWorkspaceIcons reach format-icons" = chk (iconsMissing == [ ] && icons ? default) "icons missing: ${toString iconsMissing}";
      "hyprland: unit bound to hyprland-session.target" = chk (svc.Install.WantedBy == [ "hyprland-session.target" ] && svc.Unit.PartOf == [ "hyprland-session.target" ]) "WantedBy ${toString svc.Install.WantedBy}";
    };

  mangoChecks = c: monStrs:
    let
      bars = barsOf c "mango";
      names = monitorNames monStrs;
      outputs = map (b: b.output or null) bars;
      svc = svcOf c "mango";
      wrongPerMonitor = lib.concatMap
        (b:
          lib.filter (m: !(has "--arg mon \"${b.output}\"" (b.${m}.exec or ""))) [ "custom/tags" "custom/layout" "custom/window" ])
        (lib.filter (b: b ? output) bars);
      layoutSymbols = [ "S" "T" "M" "G" "K" "CT" "VT" "VS" "VG" "VK" "RT" "DW" "F" "VF" ];
      layoutExec = (lib.head bars)."custom/layout".exec;
      symbolsMissing = lib.filter (s: !(has "${s})" layoutExec)) layoutSymbols;
    in
    barCommon c "mango" bars // {
      "mango: bar count equals monitor count (>=1)" = chk (builtins.length bars == lib.max 1 (builtins.length names)) "${toString (builtins.length bars)} bars for ${toString (builtins.length names)} monitors";
      "mango: every monitor string parses to a name" = chk (lib.all (s: lib.hasPrefix "name:" s) monStrs && lib.all (n: n != "" && !(has "," n)) names) "unparseable monitor strings: ${toString monStrs}";
      "mango: bar outputs equal monitor names, in order" = chk (names == [ ] || outputs == names) "outputs ${toString outputs} vs monitors ${toString names}";
      "mango: bar outputs are distinct" = chk (lib.unique outputs == outputs) "duplicate outputs: ${toString outputs}";
      "mango: no monitors gives one bar without output" = chk (names != [ ] || (builtins.length bars == 1 && !((lib.head bars) ? output))) "bars: ${toString (builtins.length bars)}";
      "mango: per-monitor modules use their own monitor name" = allOk wrongPerMonitor "modules not bound to their output";
      "mango: fallback bar resolves the focused monitor at runtime" = chk (names != [ ] || has "select(.active == true) | .name" (lib.head bars)."custom/tags".exec) "fallback custom/tags lacks focused-monitor lookup";
      "mango: custom/layout case covers every layout symbol" = chk (symbolsMissing == [ ]) "missing: ${toString symbolsMissing}";
      "mango: unit bound to mango-session.target" = chk (svc.Install.WantedBy == [ "mango-session.target" ] && svc.Unit.PartOf == [ "mango-session.target" ]) "WantedBy ${toString svc.Install.WantedBy}";
    };

  niriChecks = c:
    let
      bars = barsOf c "niri";
      bar = lib.head bars;
      opts = c.myconfig.programs.waybar-niri;
      svc = svcOf c "niri";
      layoutMissing = lib.filter (k: (bar."niri/language".${k} or null) != opts.waybarLayout.${k}) (builtins.attrNames opts.waybarLayout);
    in
    barCommon c "niri" bars // {
      "niri: single bar" = chk (builtins.length bars == 1) "expected one bar, got ${toString (builtins.length bars)}";
      "niri: language on-click switches layout via niri msg" = chk (bar."niri/language".on-click == "niri msg action switch-layout-next") "on-click: ${bar."niri/language".on-click or "<none>"}";
      "niri: workspaces on-click is activate" = chk (bar."niri/workspaces".on-click == "activate") "on-click: ${bar."niri/workspaces".on-click or "<none>"}";
      "niri: waybarLayout override wins in niri/language" = chk (layoutMissing == [ ]) "not applied: ${toString layoutMissing}";
      "niri: unit bound to niri.service" = chk (svc.Install.WantedBy == [ "niri.service" ] && svc.Unit.PartOf == [ "niri.service" ] && svc.Unit.After == [ "niri.service" ]) "WantedBy ${toString svc.Install.WantedBy}";
    };

  sharedModules = [ "custom/weather" "custom/wifi" "custom/bluetooth" "custom/mic" "custom/coffee" "custom/airplane" "custom/notification" "pulseaudio" "battery" "clock" ];
  driftChecks = c:
    let
      hyp = lib.head (barsOf c "hyprland");
      niri = lib.head (barsOf c "niri");
      mango = lib.head (barsOf c "mango");
      mismatch = m: lib.filter (w: (w.bar.${m} or null) != (hyp.${m} or null)) [{ n = "niri"; bar = niri; } { n = "mango"; bar = mango; }];
    in
    lib.listToAttrs (map
      (m: { name = "drift: ${m} identical across hyprland/niri/mango"; value = chk (mismatch m == [ ]) "differs from hyprland copy in: ${lib.concatMapStringsSep "," (w: w.n) (mismatch m)}"; })
      sharedModules);

  perVariant = _name: c:
    let
      hasMango = c.myconfig.programs.mango.enable;
      mangoMons = c.myconfig.programs.mango.monitors;
    in
    hyprlandChecks c // niriChecks c
    // (if hasMango then mangoChecks c mangoMons // driftChecks c else { "mango: waybar absent when mango disabled" = chk (textOf c (cfgKey "mango") == null) "mango waybar config generated without mango"; });

  results = lib.mapAttrs perVariant variants;

  snippets = lib.foldl' (acc: v: acc // v) { } (lib.mapAttrsToList
    (name: c:
      lib.foldl' (a: wm: let b = barsOf c wm; in if b == null then a else a // snippetsOf "${name}/${wm}" b) { } wms)
    variants);

  jsonTexts = lib.foldl' (acc: v: acc // v) { } (lib.mapAttrsToList
    (name: c: lib.listToAttrs (lib.concatMap
      (wm: let t = textOf c (cfgKey wm); in lib.optional (t != null) { name = "${name}/${wm}"; value = t; })
      wms))
    variants);

  sample = [ "name:^DP-9$,width:1,height:1,refresh:60,x:0,y:0,scale:1" "name:eDP-1,width:1" ];
  control = {
    "monitor name parser strips anchors" = chk (monitorNames sample == [ "DP-9" "eDP-1" ]) "got ${toString (monitorNames sample)}";
    "afterBattery finds the next module" = chk (afterBattery [ "a" "battery" "custom/coffee" "z" ] == "custom/coffee" && afterBattery [ "battery" ] == null) "afterBattery mismatch";
    "airplane checks are not vacuous: some variant renders the pill" = chk (lib.any (c: lib.elem "custom/airplane" (lib.head (barsOf c "hyprland")).modules-right) (lib.attrValues variants)) "no variant renders custom/airplane, every airplane check passes vacuously";
    "after helper finds the module following any key" = chk (after "custom/coffee" [ "battery" "custom/coffee" "custom/airplane" ] == "custom/airplane" && after "custom/coffee" [ "custom/coffee" ] == null) "after mismatch";
    "script signal parser reads AIRPLANE_SIGNAL" = chk (scriptSignal "a=1\nAIRPLANE_SIGNAL=9\nb=2" == 9 && scriptSignal "x=1" == null) "parser mismatch";
    "script mode parser reads the echoed alt values" = chk (scriptModes "case x in\n a) echo online ;;\n *) echo airplane\n" == [ "airplane" ]) "mode parser mismatch";
    "always-shown detector rejects the old hidden-when-off exec" = chk (!offShown "if x; then\n  printf 'a'\nelse\n  printf '{\"text\":\"\",\"class\":\"off\"}\\n'\nfi\n") "accepted an empty off text";
    "always-shown detector accepts an off line with a glyph span" = chk (offShown "  printf '{\"text\":\"%s\",\"class\":\"off\"}\\n' \"<span color='#aabbcc'>x</span>\"\n") "rejected a valid off line";
    "undefined-module detector bites" = chk (undefinedModules { modules-left = [ "custom/x" ]; } == [ "custom/x" ]) "detector missed an undefined module";
    "undefined-module detector accepts complete bar" = chk (undefinedModules { modules-left = [ "custom/x" ]; "custom/x" = { }; } == [ ]) "detector flagged a complete bar";
    "snippet collector finds exec and on-click" = chk (lib.attrNames (snippetsOf "p" [{ "custom/a" = { exec = "x"; on-click = "y"; format = "z"; }; }]) == [ "p/bar0/custom/a.exec" "p/bar0/custom/a.on-click" ]) "collector mismatch";
    "variant without monitors has no mango monitors" = chk (noMonitors.config.myconfig.programs.mango.monitors == [ ] && full.config.myconfig.programs.mango.monitors != [ ]) "no-monitors variant not effective";
    "layout override fixture is non-empty" = chk (full.config.myconfig.programs.waybar-hyprland.waybarLayout != { } && full.config.myconfig.programs.waybar-niri.waybarLayout != { }) "waybarLayout empty on the fixture, override check would be vacuous";
  };
in
{
  inherit results snippets control;
  json-texts = jsonTexts;
}
