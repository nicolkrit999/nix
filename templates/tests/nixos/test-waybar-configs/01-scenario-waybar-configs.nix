let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  lib = flake.inputs.nixpkgs.lib;

  fx = import ../../lib/fixture-host.nix flake;
  hmOf = c: c.home-manager.users.${c.myconfig.constants.user};
  mk = lib.mkForce;

  barsOn = {
    myconfig.programs.waybar-hyprland.enable = mk true;
    myconfig.programs.waybar-niri.enable = mk true;
    myconfig.programs.waybar-mango.enable = mk true;
    myconfig.programs.waybar-driftwm.enable = mk true;
  };
  wmsOn = {
    imports = [ barsOn ];
    myconfig.programs.hyprland.enable = mk true;
    myconfig.programs.niri.enable = mk true;
    myconfig.programs.mango.enable = mk true;
    myconfig.programs.driftwm.enable = mk true;
  };
  widgetsOn = {
    myconfig.services.swaync.enable = mk true;
    myconfig.services.coffee.enable = mk true;
    myconfig.services.airplane.enable = mk true;
    myconfig.bluetooth.enable = mk true;
  };
  layout = { "format-en" = "XEN"; "format-ch" = "XCH"; plain = "DROP"; };
  options = {
    myconfig.programs.waybar-hyprland = {
      waybarLayout = mk layout;
      keyboardName = mk "test-keyboard";
      waybarWorkspaceIcons = mk { "1" = "a"; "2" = "b"; };
    };
    myconfig.programs.waybar-niri.waybarLayout = mk layout;
    myconfig.programs.waybar-mango.waybarLayout = mk layout;
    myconfig.programs.waybar-driftwm.waybarLayout = mk layout;
    myconfig.programs.mango.monitors = mk [
      "name:^DP-1$,width:3840,height:2160,refresh:240,x:1440,y:560,scale:1.5"
      "name:^DP-2$,width:3840,height:2160,refresh:144,x:0,y:0,scale:1.5,rr:1"
    ];
  };
  full = fx.mkNixos [ wmsOn widgetsOn options ];
  widgetsOff = {
    myconfig.services.swaync.enable = mk false;
    myconfig.services.coffee.enable = mk false;
    myconfig.services.airplane.enable = mk false;
    myconfig.bluetooth.enable = mk false;
  };
  bare = fx.mkNixos [ wmsOn widgetsOff options { myconfig.programs.waybar-hyprland.keyboardName = lib.mkOverride 10 ""; myconfig.constants.hostname = lib.mkOverride 10 "another-host"; } ];
  noMango = fx.mkNixos [ wmsOn options { myconfig.programs.mango.enable = lib.mkOverride 10 false; } ];
  noMonitors = fx.mkNixos [ wmsOn widgetsOn options { myconfig.programs.mango.monitors = lib.mkOverride 10 [ ]; myconfig.bluetooth.enable = lib.mkOverride 10 false; } ];

  kdeOnly = fx.mkNixos [
    barsOn
    {
      myconfig.programs.kde.enable = mk true;
      myconfig.programs.hyprland.enable = mk false;
      myconfig.programs.niri.enable = mk false;
      myconfig.programs.mango.enable = mk false;
      myconfig.programs.driftwm.enable = mk false;
    }
  ];

  variants = {
    fixture-full = full.config;
    fixture-bare = bare.config;
    fixture-no-mango = noMango.config;
    fixture-mango-no-monitors = noMonitors.config;
  };

  has = lib.hasInfix;
  chk = cond: msg: if cond then "ok" else "FAIL: ${msg}";
  allOk = bad: msg: chk (bad == [ ]) "${msg}: ${lib.concatStringsSep ", " bad}";

  wms = [ "hyprland" "mango" "niri" "driftwm" ];
  cfgKey = wm: "waybar-${wm}/config";
  cssKey = wm: "waybar-${wm}/style.css";
  textOf = c: key: let f = (hmOf c).xdg.configFile; in if f ? ${key} then builtins.unsafeDiscardStringContext f.${key}.text else null;
  ccJsonKey = wm: "waybar-${wm}/control-center.json";
  ccCssKey = wm: "waybar-${wm}/control-center.css";
  ccOf = c: wm: let t = textOf c (ccJsonKey wm); in if t == null then { } else builtins.fromJSON t;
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
  noCtx = builtins.unsafeDiscardStringContext;
  panels = import ../../../../modules/nixos/programs/waybar/panel-lib.nix { inherit (full) pkgs; };
  wp = noCtx (lib.getExe panels.opener);
  storeExe = p: noCtx (lib.getExe p);
  closing = cmd: "${wp} close; ${cmd}";
  viaWindow = name: launcher: cmd: "${wp} toggle ${name} ${launcher}${wp} run ${name} ${cmd}";
  calBinOf = cmd: let m = builtins.match ".* toggle calendar (/nix/store/[a-z0-9]+-waybar-calendar/bin/waybar-calendar) toggle .*" cmd; in if m == null then "<no calendar binary>" else lib.head m;
  isClickKey = k: builtins.match "(on-click|on-double-click|on-triple-click).*|menu|menu-file|menu-actions|actions" k != null;
  clicksOf = bar: lib.listToAttrs (lib.concatLists (lib.mapAttrsToList
    (m: v: lib.optionals (builtins.isAttrs v) (map (k: { name = "${m} ${k}"; value = v.${k}; }) (lib.filter isClickKey (builtins.attrNames v))))
    bar));
  clickDiff = want: got: lib.filter (k: (want.${k} or null) != (got.${k} or null)) (lib.unique (builtins.attrNames want ++ builtins.attrNames got));
  wantClicks = c: wm: bar:
    let
      pkgs = full.pkgs;
      center = bar."custom/control-center" or { };
      ccBin = ccBinOf (noCtx (center.exec or ""));
      calBin = calBinOf (noCtx (bar.clock.on-click-right or ""));
      term = c.myconfig.constants.terminal.name;
    in
    {
      "pulseaudio on-click" = viaWindow "volume" "" (storeExe pkgs.pavucontrol);
      "pulseaudio on-click-right" = closing "${noCtx (lib.getExe' pkgs.wireplumber "wpctl")} set-mute @DEFAULT_AUDIO_SINK@ toggle";
      "custom/wifi on-click" = viaWindow "network" "" "${noCtx "${pkgs.networkmanagerapplet}"}/bin/nm-connection-editor";
      "custom/performance on-click" = viaWindow "performance" "${term} -e " (storeExe pkgs.btop);
      "custom/control-center on-click" = "${wp} toggle control-center ${toString ccBin} toggle ${ccArgs wm} --style \"$HOME/.config/waybar-${wm}/control-center.css\"";
      "clock on-click" = "${wp} close";
      "clock on-click-right" = "${wp} toggle calendar ${calBin} toggle ${calArgs wm}";
      "cffi/shelf on-click-right" = "${wp} close";
      "custom/coffee on-click" = closing (toggleCmd c);
      "custom/notification on-click" = "${wp} toggle notifications";
      "custom/notification on-click-right" = "${wp} close notifications; swaync-client -d -sw";
    }
    // {
      hyprland = { "hyprland/window on-click" = "${wp} close"; };
      niri = { "niri/workspaces on-click" = "activate"; "custom/window on-click" = "${wp} close"; };
      driftwm = { "custom/window on-click" = "${wp} close"; };
      mango = {
        "custom/window on-click" = "${wp} close";
        "custom/layout on-click-right" = closing "mmsg dispatch setlayout,scroller";
        "custom/layout on-click" = closing "cur=$(mmsg get all-monitors 2>/dev/null | ${noCtx "${pkgs.jq}"}/bin/jq -r '.monitors[] | select(.active == true) | .layout_symbol'); if [ \"$cur\" = \"S\" ]; then mmsg dispatch setlayout,tile; else mmsg dispatch setlayout,scroller; fi";
      };
    }.${wm};

  panelScript = builtins.readFile ../../../../modules/nixos/programs/waybar/panel.sh;
  panelList =
    let l = lib.filter (lib.hasPrefix "panels=\"") (lib.splitString "\n" panelScript);
    in lib.optionals (l != [ ]) (lib.splitString " " (lib.removeSuffix "\"" (lib.removePrefix "panels=\"" (lib.head l))));
  toggledIn = captures "waybar-panel\"? \"?toggle\"? \"?([a-z-]+)";

  wmBindsOf = c:
    let hm = hmOf c; in {
      hyprland = map (b: (builtins.elemAt b._args 1).expr or "") (lib.filter (b: builtins.head b._args == "SUPER + N") hm.wayland.windowManager.hyprland.settings.bind);
      niri = lib.optional (hm.programs.niri.settings.binds ? "Mod+N") (builtins.toJSON hm.programs.niri.settings.binds."Mod+N".action.spawn);
      mango = lib.filter (lib.hasPrefix "SUPER,N,") hm.wayland.windowManager.mango.settings.bind;
      driftwm = lib.optional (hm.wayland.windowManager.driftwm.settings.keybindings ? "mod+n") hm.wayland.windowManager.driftwm.settings.keybindings."mod+n";
    };
  wantBinds = {
    hyprland = [ "hl.dsp.exec_cmd(\"waybar-panel toggle notifications\")" ];
    niri = [ (builtins.toJSON [ "waybar-panel" "toggle" "notifications" ]) ];
    mango = [ "SUPER,N,spawn,waybar-panel toggle notifications" ];
    driftwm = [ "spawn waybar-panel toggle notifications" ];
  };

  isPatchedSwaync = p: lib.hasInfix "set_exclusive_zone (this, 0)" (p.postPatch or "") && p.outPath != full.pkgs.swaynotificationcenter.outPath;
  swayncIn = c: lib.filter (p: lib.getName p == lib.getName full.pkgs.swaynotificationcenter) (hmOf c).home.packages;
  openerIn = c: lib.any (p: (p.outPath or null) == panels.opener.outPath) (hmOf c).home.packages;

  panelChecks = c: wm: bars:
    let
      cc = ccOf c wm;
      bad = lib.concatMap (b: clickDiff (wantClicks c wm b) (clicksOf b)) bars;
      popupTop = (calOf c wm).top or 0;
      bar0 = lib.head bars;
      svc = (hmOf c).services.swaync;
    in
    {
      "${wm}: panel: every click command of every bar is exactly the expected one through waybar-panel" = chk (bad == [ ]) "differing clicks: ${toString (lib.unique bad)}; got ${builtins.toJSON (lib.filterAttrs (k: _: lib.elem k bad) (clicksOf bar0))}";
      "${wm}: panel: waybar-panel is installed with the bar" = chk (openerIn c) "not in home.packages";
      "${wm}: panel: control-center.json bluetoothOpen and airplaneMenu open through waybar-panel, null when disabled" = chk
        (cc ? bluetoothOpen && cc ? airplaneMenu
        && cc.bluetoothOpen == (if c.myconfig.bluetooth.enable then viaWindow "bluetooth" "" "blueman-manager" else null)
        && cc.airplaneMenu == (if airplaneOn c then viaWindow "airplane-menu" "" "${airplaneBin c} pick" else null))
        "bluetoothOpen ${toString (cc.bluetoothOpen or "null")}, airplaneMenu ${toString (cc.airplaneMenu or "null")}";
      "${wm}: panel: the popups leave closing other panels to waybar-panel" = chk (!(cc ? closeNotifications) && !(calOf c wm ? closeNotifications)) "closeNotifications still in a popup json";
      "${wm}: panel: both popups have the same top gap, measured from under the bar" = chk (popupTop > 0 && popupTop < bar0.height && (cc.top or null) == popupTop) "calendar ${toString popupTop}, control center ${toString (cc.top or "none")}, bar height ${toString bar0.height}";
    }
    // lib.optionalAttrs (swayncOn c) {
      "${wm}: panel: swaync runs the patched package and no other swaync is in home.packages" = chk (svc.package.outPath == panels.swaync.outPath && isPatchedSwaync svc.package && swayncIn c != [ ] && lib.all (p: p.outPath == svc.package.outPath) (swayncIn c)) "package ${svc.package.name}, home.packages ${toString (map (p: noCtx p.outPath) (swayncIn c))}";
    };

  openerChecks =
    let
      text = panels.opener.text or "";
      want = [ "coreutils" "procps" "systemd" "util-linux" ];
      names = toggledIn (lib.concatMapStrings (wm: (textOf full.config (cfgKey wm)) + (textOf full.config (ccJsonKey wm))) wms)
        ++ toggledIn (builtins.toJSON (wmBindsOf full.config));
      binds = wmBindsOf full.config;
    in
    {
      "waybar-panel is panel.sh with errexit, nounset, pipefail and its tools on PATH" = chk (has panelScript text && has "set -o errexit" text && has "set -o nounset" text && has "set -o pipefail" text && lib.all (n: has "${noCtx (lib.getBin full.pkgs.${n}).outPath}/bin" (noCtx text)) want) "unexpected script text";
      "panel names the bar and shortcuts toggle are exactly the ones panel.sh closes" = chk (panelList != [ ] && sorted (lib.unique names) == sorted panelList) "used ${toString (sorted (lib.unique names))}, panel.sh ${toString panelList}";
    }
    // lib.listToAttrs (map (wm: { name = "${wm}: notifications shortcut runs waybar-panel toggle notifications"; value = chk (binds.${wm} == wantBinds.${wm}) "got ${builtins.toJSON binds.${wm}}"; }) wms);
  coffeeOn = c: c.myconfig.services.coffee.enable or false;
  toggleCmd = c: "${builtins.unsafeDiscardStringContext c.myconfig.services.coffee.togglePackage.outPath}/bin/coffee-toggle";
  toggleInstalled = c: lib.any (p: (p.outPath or null) == c.myconfig.services.coffee.togglePackage.outPath) (hmOf c).home.packages;
  airplaneOn = c: c.myconfig.services.airplane.enable or false;
  airplaneBin = c: "${builtins.unsafeDiscardStringContext c.myconfig.services.airplane.package.outPath}/bin/airplane";
  airplaneInstalled = c: lib.any (p: (p.outPath or null) == c.myconfig.services.airplane.package.outPath) (hmOf c).home.packages;
  airplaneSrc = builtins.readFile ../../../../modules/nixos/services/airplane/airplane.sh;
  ccSrc = builtins.readFile ../../../../modules/nixos/programs/waybar/control-center.py;
  scriptSignal = text:
    let l = lib.filter (lib.hasPrefix "AIRPLANE_SIGNAL=") (lib.splitString "\n" text);
    in if l == [ ] then null else lib.toInt (lib.removePrefix "AIRPLANE_SIGNAL=" (lib.head l));
  scriptModes = text: lib.filter (m: has "echo ${m}\n" (text + "\n")) [ "online" "wifi-off" "airplane" ];
  offShown = exec:
    let offLines = lib.filter (has ''"class":"off"'') (lib.splitString "\n" exec);
    in offLines != [ ] && lib.all (l: has ''"text":"%s"'' l && builtins.match ''.*"<span color='#[0-9a-f]{6}'>[^<]+</span>".*'' l != null) offLines;
  captures = re: text: lib.unique (map builtins.head (lib.filter builtins.isList (builtins.split re text)));
  sorted = lib.sort (a: b: a < b);
  barStates = src: captures "return \"([a-z]+)\"" (lib.head (lib.splitString "def layout_label" (lib.last (lib.splitString "def bar_state" src))));
  panelColors = captures "\"(base0[0-9A-F])\"";
  cssRefs = css: lib.filter (n: n != "define") (captures "@([A-Za-z0-9_]+)" css);
  cssDefs = captures "@define-color ([A-Za-z0-9_]+) ";
  perfSrc = builtins.readFile ../../../../modules/nixos/programs/waybar/performance.py;
  perfLevelBody = lib.head (lib.splitString "def main(" (lib.last (lib.splitString "def level(" perfSrc)));
  perfLevels = captures "\"([a-z]+)\"" (lib.concatStringsSep "\n" (lib.filter (lib.hasInfix "return ") (lib.splitString "\n" perfLevelBody)));
  perfParts = lib.splitString "performanceModule = cpuHotTemp: {" (builtins.readFile ../../../../modules/nixos/programs/waybar/contrast-lib.nix);
  perfNix = if lib.length perfParts != 2 then "" else lib.head (lib.splitString "controlCenterConfig" (lib.last perfParts));
  hostWords = [ "hostname" "hostName" "gethostname" "uname" "platform." "chassis" "dmi" "isLaptop" "isDesktop" "power_supply" ];
  hostRefs = text: lib.filter (w: has w text) hostWords;
  perfOf = c: wm: (lib.head (barsOf c wm))."custom/performance" or { };
  perfHot = e:
    let m = builtins.match "/nix/store/[a-z0-9]+-python3-[^ /]+/bin/python3 -I /nix/store/[a-z0-9]+-waybar-performance/performance\\.py --cpu-hot ([0-9]+) .*" (builtins.unsafeDiscardStringContext e);
    in if m == null then null else lib.toInt (lib.head m);
  hotOpt = c: wm: c.myconfig.programs."waybar-${wm}".cpuHotTemp;
  panelHost = fx.mkNixos [ wmsOn options { myconfig.services.sensor-panel = { enable = true; connector = "DP-3"; cpuTempLimit = 83; cpuTempSensor = "k10temp/Tctl"; gpuPciAddress = "0000:03:00.0"; cpuLiquidSensor = "nct6687/SMBus 1"; gpuLiquidSensor = "nct6687/SMBus 0"; }; } ];
  diskHost = fx.mkNixos [ wmsOn options { myconfig.programs.waybar-performance.disks = [{ label = "Games"; path = "/mnt/data/games"; temperature = true; }]; } ];
  ownTemps = { hyprland = 71; mango = 72; niri = 73; driftwm = 74; };
  ownTempHost = fx.mkNixos [ wmsOn options { myconfig.programs = lib.mapAttrs' (wm: t: lib.nameValuePair "waybar-${wm}" { cpuHotTemp = mk t; }) ownTemps; myconfig.constants.terminal.name = lib.mkOverride 10 "test-terminal"; } ];
  perfClick = terminal: e: builtins.match "(${wpRe}) toggle performance ${terminal} -e (${wpRe}) run performance /nix/store/[a-z0-9]+-btop[^ /]*/bin/btop" e != null;
  expectedRight = c:
    [ "cffi/shelf" "pulseaudio" "custom/wifi" ]
    ++ lib.optional (coffeeOn c) "custom/coffee"
    ++ [ "custom/performance" "custom/control-center" ]
    ++ lib.optional (swayncOn c) "custom/notification";
  ccBinOf = exec: let m = builtins.match "(/nix/store/[^ ]+/bin/waybar-control-center) status .*" exec; in if m == null then null else lib.head m;
  ccArgs = wm: "--config \"$HOME/.config/waybar-${wm}/control-center.json\"";
  powerVerbs = [ "suspend" "reboot" "poweroff" ];
  isSystemctl = verb: cmd: builtins.match "/nix/store/[a-z0-9]+-systemd-[^ /]+/bin/systemctl ${verb}" cmd != null;
  wrongPower = cc: lib.filter (v: !(isSystemctl v (cc.${v} or ""))) powerVerbs;
  strayPower = cc: lib.filter (k: !(lib.elem k powerVerbs) && builtins.isString cc.${k} && builtins.match ".*(systemctl|loginctl|shutdown|poweroff|reboot).*" cc.${k} != null) (builtins.attrNames cc);

  audioHints = "\nClick to open the volume mixer\nRight click to mute or unmute\nScroll to change the volume by 5%";
  audioTip = a:
    let t = a.tooltip-format or "";
    in has "{desc}" t && has "{volume}%" t && lib.hasSuffix audioHints t && lib.hasSuffix "/bin/pavucontrol" (a.on-click or "");
  wpRe = "/nix/store/[a-z0-9]+-waybar-panel/bin/waybar-panel";
  sinkMute = a: builtins.match "${wpRe} close; /nix/store/[a-z0-9]+-wireplumber-[^ /]+/bin/wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle" (a.on-click-right or "") != null;
  audioControls = a: sinkMute a && (a.scroll-step or null) == 5;

  calSrc = builtins.readFile ../../../../modules/nixos/programs/waybar/calendar-popup.py;
  calColors = captures "rgba\\(\"([a-z]+)\"" calSrc;
  calArgs = wm: "--config \"$HOME/.config/waybar-${wm}/calendar.json\" --style \"$HOME/.config/waybar-${wm}/calendar.css\"";
  calClick = wm: cmd:
    let m = builtins.match "${wpRe} toggle calendar /nix/store/[a-z0-9]+-waybar-calendar/bin/waybar-calendar toggle (.*)" cmd;
    in m == [ (calArgs wm) ];
  isCalStop = line: builtins.match "/nix/store/[a-z0-9]+-procps-[^ /]+/bin/pkill -u \"[$]USER\" -f 'waybar-calendar[(]-wrapped[)][?] toggle' [|][|] true" line != null;
  isShelfStop = line: builtins.match "/nix/store/[a-z0-9]+-procps-[^ /]+/bin/pkill -u \"[$]USER\" -f 'waybar-shelf[(]-wrapped[)][?] toggle' [|][|] true" line != null;
  shelfArgs = wm: "--config \"$HOME/.config/waybar-${wm}/shelf.json\" --style \"$HOME/.config/waybar-${wm}/shelf.css\"";
  shelfJsonKey = wm: "waybar-${wm}/shelf.json";
  shelfCssKey = wm: "waybar-${wm}/shelf.css";
  shelfOf = c: wm: let t = textOf c (shelfJsonKey wm); in if t == null then { } else builtins.fromJSON t;
  shelfBin = m: let r = builtins.match "(/nix/store/[a-z0-9]+-waybar-shelf/bin/waybar-shelf)" (noCtx (m.command or "")); in if r == null then "<no shelf binary>" else lib.head r;

  shelfChecks = c: wm: bars:
    let
      bar0 = lib.head bars;
      m = bar0."cffi/shelf" or { };
      cfg = shelfOf c wm;
      css = textOf c (shelfCssKey wm);
      palette = (hmOf c).lib.stylix.colors.withHashtag;
      undefined = lib.subtractLists (cssDefs css) (cssRefs css);
      lines = onChangeLines c;
      span = "<span color='#[0-9a-fA-F]{6}'>[^<]+</span>";
    in
    {
      "${wm}: shelf: cffi/shelf is first of modules-right and loads the plugin library on every bar" = chk (lib.all (b: lib.head b.modules-right == "cffi/shelf" && builtins.match "/nix/store/[a-z0-9]+-waybar-shelf-module/lib/libwaybar-shelf[.]so" (noCtx (b."cffi/shelf".module_path or "")) != null) bars) "module_path ${m.module_path or "none"}";
      "${wm}: shelf: popup-command toggles the shelf panel through waybar-panel with this bar's json and css" = chk (noCtx (m.popup-command or "") == "${wp} toggle shelf ${shelfBin m} toggle ${shelfArgs wm}") "popup-command ${m.popup-command or "none"}";
      "${wm}: shelf: icon only when empty, icon and count when holding files" = chk (builtins.match "${span}" (m.format-empty or "") != null && (m.format or "") == "${m.format-empty or ""} {}") "format ${m.format or "none"}, empty ${m.format-empty or "none"}";
      "${wm}: shelf: shelf.json paints the palette base00 and base05, paste is wl-paste" = chk ((cfg.colors or { }) == { panel = palette.base00; line = palette.base05; } && builtins.match "/nix/store/[a-z0-9]+-wl-clipboard-[^ /]+/bin/wl-paste" (cfg.paste or "") != null) "json ${builtins.toJSON cfg}";
      "${wm}: shelf: popup has the calendar's top gap and stays inside the right margin" = chk ((cfg.top or 0) > 0 && cfg.top == (calOf c wm).top && (cfg.right or 0) >= bar0.margin-right) "top ${toString (cfg.top or "none")}, right ${toString (cfg.right or "none")}";
      "${wm}: shelf: shelf.css references only defined colors and has the resolved font" = chk (css != null && undefined == [ ] && cssRefs css != [ ] && !(has "@fontPropo@" css)) "undefined: ${toString (if css == null then [ "no css" ] else undefined)}";
      "${wm}: shelf: a changed bar config drops the resident popup" = chk (lib.count isShelfStop (lines (cfgKey wm)) == 1) "onChange ${toString (lines (cfgKey wm))}";
      "${wm}: shelf: changed shelf.json or shelf.css drops the resident popup" = chk (lib.all (k: let l = lines k; in lib.length l == 1 && isShelfStop (lib.head l)) [ (shelfJsonKey wm) (shelfCssKey wm) ]) "onChange ${toString (lines (shelfJsonKey wm) ++ lines (shelfCssKey wm))}";
    };

  isCcStop = line: builtins.match ".*/bin/pkill .*'waybar-control-center[(]-wrapped[)][?] toggle'.*" line != null;
  onChangeLines = c: key: lib.filter (l: l != "") (lib.splitString "\n" (builtins.unsafeDiscardStringContext ((hmOf c).xdg.configFile.${key}.onChange or "")));
  clockUntouched = c: clock:
    let span = "<span color='#[0-9a-fA-F]{6}'>[^<]*</span> ";
    in builtins.match "${span}[{]:%d %b [|] %I:%M %p[}]" (clock.format or "") != null
      && builtins.match "${span}[{]:%I:%M %p[}]" (clock.format-alt or "") != null
      && (clock.locale or null) == c.myconfig.constants.mainLocale
      && !(clock ? format-alt-click) && builtins.match "${wpRe} close" (clock.on-click or "") != null;
  clockQuiet = clock: (clock.tooltip or true) == false && !(clock ? tooltip-format) && !(clock ? calendar);
  calJsonKey = wm: "waybar-${wm}/calendar.json";
  calCssKey = wm: "waybar-${wm}/calendar.css";
  calOf = c: wm: let t = textOf c (calJsonKey wm); in if t == null then { } else builtins.fromJSON t;

  calendarChecks = c: wm: bars:
    let
      bar0 = lib.head bars;
      clock = bar0.clock or { };
      cal = calOf c wm;
      css = textOf c (calCssKey wm);
      palette = (hmOf c).lib.stylix.colors.withHashtag;
      undefined = lib.subtractLists (cssDefs css) (cssRefs css);
      lines = onChangeLines c;
    in
    {
      "${wm}: calendar: clock has no tooltip, tooltip-format or calendar block" = chk (lib.all (b: clockQuiet (b.clock or { })) bars) "clock ${builtins.toJSON clock}";
      "${wm}: calendar: clock format, format-alt and locale are unchanged, left click keeps waybar's toggle and only closes panels" = chk (lib.all (b: clockUntouched c (b.clock or { })) bars) "clock ${builtins.toJSON clock}";
      "${wm}: calendar: right click toggles the calendar panel with waybar-calendar and this bar's json and css" = chk (lib.all (b: calClick wm (b.clock.on-click-right or "")) bars) "on-click-right ${clock.on-click-right or "none"}";
      "${wm}: calendar: calendar.json and calendar.css are generated" = chk (cal != { } && css != null && has ".day.today" css) "missing calendar json/css";
      "${wm}: calendar: calendar.css references only defined colors, fg_today among them" = chk (css != null && undefined == [ ] && lib.elem "fg_today" (cssRefs css) && lib.elem "fg_today" (cssDefs css)) "undefined: ${toString (if css == null then [ ] else undefined)}";
      "${wm}: calendar: json passes the bar locale and a glibc locale command" = chk ((cal.locale or null) == c.myconfig.constants.mainLocale && builtins.match "/nix/store/[a-z0-9]+-glibc-[^ /]+/bin/locale" (cal.localeCommand or "") != null) "locale ${toString (cal.locale or "none")}, localeCommand ${cal.localeCommand or "none"}";
      "${wm}: calendar: colors.panel and colors.line are the palette base00 and base05, all the popup paints" = chk ((cal.colors or { }) == { panel = palette.base00; line = palette.base05; } && calColors != [ ] && lib.subtractLists (builtins.attrNames (cal.colors or { })) calColors == [ ]) "colors ${builtins.toJSON (cal.colors or null)}, asked ${toString calColors}";
      "${wm}: calendar: a changed bar config drops both resident popups" = chk (lib.count isCalStop (lines (cfgKey wm)) == 1 && lib.count isCcStop (lines (cfgKey wm)) == 1) "onChange ${toString (lines (cfgKey wm))}";
      "${wm}: calendar: changed calendar.json or calendar.css drops the resident popup" = chk (lib.all (k: let l = lines k; in lib.length l == 1 && isCalStop (lib.head l)) [ (calJsonKey wm) (calCssKey wm) ]) "onChange ${toString (lines (calJsonKey wm) ++ lines (calCssKey wm))}";
    };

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
      center = bar0."custom/control-center" or { };
      cc = ccOf c wm;
      ccCss = textOf c (ccCssKey wm);
      ccBin = ccBinOf (builtins.unsafeDiscardStringContext (center.exec or ""));
      otherSignals = lib.concatMap (m: lib.optional (bar0 ? ${m} && builtins.isAttrs bar0.${m} && bar0.${m} ? signal) bar0.${m}.signal) (lib.filter (m: m != "custom/control-center") (modulesOf bar0));
      icons = sorted (builtins.attrNames (center.format-icons or { }));
      bareSpan = v: builtins.match "<span color='#[0-9a-fA-F]{6}'>[^< ]+</span>" v != null;
      undefinedRefs = lib.subtractLists (cssDefs ccCss) (cssRefs ccCss);
      perf = bar0."custom/performance" or { };
      perfIcons = builtins.attrValues (perf.format-icons or { });
    in
    calendarChecks c wm bars // shelfChecks c wm bars // panelChecks c wm bars // {
      "${wm}: config is non-empty JSON" = chk (bars != [ ] && lib.all (b: b ? layer && b ? modules-right) bars) "no bar with layer/modules-right";
      "${wm}: every listed module is defined" = allOk (lib.concatMap undefinedModules bars) "undefined modules";
      "${wm}: custom/notification iff swaync enabled" = chk (notifPresent == swayncOn c && (!notifPresent || bar0 ? "custom/notification")) "notification module ${toString notifPresent} vs swaync ${toString (swayncOn c)}";
      "${wm}: modules-right is shelf, pulseaudio, wifi, coffee?, performance, control-center, notification?" = chk (lib.all (b: b.modules-right == expectedRight c) bars) "got ${toString bar0.modules-right}, want ${toString (expectedRight c)}";
      "${wm}: pulseaudio tooltip shows device and volume, ends with the click and scroll hints, click opens pavucontrol" = chk (lib.all (b: audioTip (b.pulseaudio or { })) bars) "tooltip ${builtins.toJSON (bar0.pulseaudio.tooltip-format or null)}, on-click ${bar0.pulseaudio.on-click or "none"}";
      "${wm}: pulseaudio right click toggles the default sink mute with the store wpctl, scroll step is 5" = chk (lib.all (b: audioControls (b.pulseaudio or { })) bars) "on-click-right ${bar0.pulseaudio.on-click-right or "none"}, scroll-step ${toString (bar0.pulseaudio.scroll-step or "none")}";
      "${wm}: custom/performance is a polled json module" = chk (perf.return-type or "" == "json" && perf.format or "" == "{icon}" && (perf.interval or 0) > 0 && perf.interval <= 10) "return-type ${perf.return-type or "none"}, interval ${toString (perf.interval or "none")}";
      "${wm}: custom/performance format-icons cover exactly the levels performance.py returns" = chk (sorted (builtins.attrNames (perf.format-icons or { })) == sorted perfLevels && perfLevels != [ ]) "icons ${toString (builtins.attrNames (perf.format-icons or { }))}, levels ${toString perfLevels}";
      "${wm}: custom/performance icons differ per level" = chk (lib.length (lib.unique perfIcons) == 2) "icons not distinct";
      "${wm}: custom/performance runs the packaged performance.py with this waybar's cpuHotTemp" = chk (perfHot (perf.exec or "") == hotOpt c wm) "exec ${perf.exec or "none"}, option ${toString (hotOpt c wm)}";
      "${wm}: custom/performance click toggles btop in the configured terminal as the performance panel" = chk (perfClick c.myconfig.constants.terminal.name (builtins.unsafeDiscardStringContext (perf.on-click or ""))) "on-click ${perf.on-click or "none"}";
      "${wm}: custom/coffee defined iff coffee enabled" = chk (coffeePresent == coffeeOn c && (!coffeePresent || bar0 ? "custom/coffee")) "coffee module ${toString coffeePresent} vs coffee ${toString (coffeeOn c)}";
      "${wm}: custom/coffee refreshes on signal 8 and tests coffee.service" = chk (!coffeePresent || (coffee.signal or null == 8 && coffee.return-type or "" == "json" && has "is-active --quiet coffee.service" (coffee.exec or ""))) "signal ${toString (coffee.signal or "none")}, return-type ${coffee.return-type or "none"}";
      "${wm}: custom/coffee left-click closes panels, then runs the installed coffee-toggle by store path, no right-click" = chk (!coffeePresent || (coffee.on-click or "" == closing (toggleCmd c) && toggleInstalled c && !(coffee ? on-click-right) && !(coffee ? on-click-middle))) "on-click ${coffee.on-click or "none"} vs ${toggleCmd c}, installed ${toString (toggleInstalled c)}";
      "${wm}: custom/coffee is always shown (off prints class off with a glyph) and re-polls every <= 10 s" = chk (!coffeePresent || (offShown (coffee.exec or "") && (coffee.interval or 0) > 0 && coffee.interval <= 10)) "interval ${toString (coffee.interval or "none")}, off branch shown ${toString (offShown (coffee.exec or ""))}";
      "${wm}: control-center signal equals the airplane script's RTMIN signal and is unique" = chk (center.signal or null == scriptSignal airplaneSrc && scriptSignal airplaneSrc != null && !(lib.elem center.signal otherSignals)) "signal ${toString (center.signal or "none")}, script ${toString (scriptSignal airplaneSrc)}, others ${toString otherSignals}";
      "${wm}: control-center is a polled json module" = chk (center.return-type or "" == "json" && (center.interval or 0) > 0) "return-type ${center.return-type or "none"}, interval ${toString (center.interval or "none")}";
      "${wm}: control-center shows the icon then the status text, with no padding of its own and never hidden" = chk (center.format or "" == "{icon}{text}" && icons != [ ] && lib.all bareSpan (builtins.attrValues (center.format-icons or { })) && !(center.hide-empty-text or false)) "format ${center.format or "none"}, hide-empty-text ${lib.boolToString (center.hide-empty-text or false)}, icons ${builtins.toJSON (center.format-icons or { })}";
      "${wm}: control-center format-icons cover exactly the states bar_state returns" = chk (icons == sorted (barStates ccSrc) && icons != [ ]) "icons ${toString icons}, states ${toString (barStates ccSrc)}";
      "${wm}: control-center on-click toggles the control-center panel with this bar's json and css" = chk (ccBin != null && center.on-click or "" == "${wp} toggle control-center ${toString ccBin} toggle ${ccArgs wm} --style \"$HOME/.config/waybar-${wm}/control-center.css\"" && center.exec == "${toString ccBin} status ${ccArgs wm}") "exec ${center.exec or "none"}, on-click ${center.on-click or "none"}";
      "${wm}: control-center.json and control-center.css are generated" = chk (cc != { } && ccCss != null && has ".panel" ccCss) "missing panel json/css";
      "${wm}: control-center.css references only defined colors" = chk (ccCss != null && undefinedRefs == [ ] && cssRefs ccCss != [ ]) "undefined: ${toString undefinedRefs}";
      "${wm}: control-center.json has every color the panel asks for" = chk (lib.subtractLists (builtins.attrNames (cc.colors or { })) (panelColors ccSrc) == [ ] && panelColors ccSrc != [ ]) "missing: ${toString (lib.subtractLists (builtins.attrNames (cc.colors or { })) (panelColors ccSrc))}";
      "${wm}: panel stays inside the bar's right margin" = chk ((cc.right or 0) >= bar0.margin-right) "right ${toString (cc.right or "none")}";
      "${wm}: power commands are systemctl suspend, reboot, poweroff" = chk (wrongPower cc == [ ]) "wrong: ${lib.concatMapStringsSep ", " (v: "${v}=${cc.${v} or "<none>"}") (wrongPower cc)}";
      "${wm}: no other panel command touches power" = chk (strayPower cc == [ ]) "power verbs in: ${toString (strayPower cc)}";
      "${wm}: panel airplane bin is the installed airplane, null when disabled" = chk (cc ? airplane && (if airplaneOn c then cc.airplane == airplaneBin c && airplaneInstalled c else cc.airplane == null)) "airplane ${toString (cc.airplane or "null")}, enabled ${toString (airplaneOn c)}";
      "${wm}: panel bluetoothToggle is a command iff bluetooth enabled, else null" = chk (cc ? bluetoothToggle && (if c.myconfig.bluetooth.enable then builtins.isString cc.bluetoothToggle && cc.bluetoothToggle != "" else cc.bluetoothToggle == null)) "bluetoothToggle ${toString (cc.bluetoothToggle or "null")}, enabled ${toString c.myconfig.bluetooth.enable}";
      "${wm}: panel weather and weatherOpen query the configured location" = chk (has "wttr.in/${lib.escapeURL c.myconfig.constants.weather}?" (cc.weather or "") && has "wttr.in/${lib.escapeURL c.myconfig.constants.weather}'" (cc.weatherOpen or "")) "weather ${cc.weather or "none"}, open ${cc.weatherOpen or "none"}";
      "${wm}: panel layouts are the format-* entries of waybarLayout" = chk ((cc.layouts or null) == lib.filterAttrs (n: _: lib.hasPrefix "format-" n) c.myconfig.programs."waybar-${wm}".waybarLayout && cc.layouts != { }) "layouts ${builtins.toJSON (cc.layouts or null)}";
      "${wm}: style.css styles #custom-control-center and its low / critical classes" = chk (has "#custom-control-center" css && has "#custom-control-center.low" css && has "#custom-control-center.critical" css) "missing rule in style.css";
      "${wm}: style.css has 16 palette defines" = chk (lib.length (lib.filter (x: x != "") (colorLines css)) == 16 && missingColors == [ ]) "missing/mismatched palette: ${toString missingColors}";
      "${wm}: style.css has rules beyond the defines" = chk (lib.stringLength css > 1500) "style.css suspiciously short";
      "${wm}: ExecStart points at the generated config and css" = chk (svc != null && has "-c %h/.config/waybar-${wm}/config" (toString exec) && has "-s %h/.config/waybar-${wm}/style.css" (toString exec)) "ExecStart: ${toString exec}";
    };

  hyprlandChecks = c:
    let
      bars = barsOf c "hyprland";
      bar = lib.head bars;
      opts = c.myconfig.programs.waybar-hyprland;
      cc = ccOf c "hyprland";
      svc = svcOf c "hyprland";
      icons = bar."hyprland/workspaces".format-icons;
      iconsMissing = lib.filter (k: (icons.${k} or null) != opts.waybarWorkspaceIcons.${k}) (builtins.attrNames opts.waybarWorkspaceIcons);
      target = if opts.keyboardName != "" then opts.keyboardName else "all";
    in
    barCommon c "hyprland" bars // {
      "hyprland: single bar" = chk (builtins.length bars == 1) "expected one bar, got ${toString (builtins.length bars)}";
      "hyprland: keyboardNext switches the configured keyboard, else all" = chk ((cc.keyboardNext or "") == "hyprctl switchxkblayout ${target} next") "keyboardNext ${cc.keyboardNext or "<none>"}, option '${opts.keyboardName}'";
      "hyprland: no legacy hyprctl dispatch in bar or panel config" = chk (!(has "hyprctl dispatch" (textOf c (cfgKey "hyprland") + textOf c (ccJsonKey "hyprland")))) "config contains legacy hyprctl dispatch";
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
      "mango: keyboardNext dispatches switch_keyboard_layout" = chk ((ccOf c "mango").keyboardNext or "" == "mmsg dispatch switch_keyboard_layout") "keyboardNext ${(ccOf c "mango").keyboardNext or "<none>"}";
      "mango: per-monitor modules use their own monitor name" = allOk wrongPerMonitor "modules not bound to their output";
      "mango: fallback bar resolves the focused monitor at runtime" = chk (names != [ ] || has "select(.active == true) | .name" (lib.head bars)."custom/tags".exec) "fallback custom/tags lacks focused-monitor lookup";
      "mango: custom/layout case covers every layout symbol" = chk (symbolsMissing == [ ]) "missing: ${toString symbolsMissing}";
      "mango: unit bound to mango-session.target" = chk (svc.Install.WantedBy == [ "mango-session.target" ] && svc.Unit.PartOf == [ "mango-session.target" ]) "WantedBy ${toString svc.Install.WantedBy}";
    };

  niriChecks = c:
    let
      bars = barsOf c "niri";
      bar = lib.head bars;
      svc = svcOf c "niri";
    in
    barCommon c "niri" bars // {
      "niri: single bar" = chk (builtins.length bars == 1) "expected one bar, got ${toString (builtins.length bars)}";
      "niri: keyboardNext switches layout via niri msg" = chk ((ccOf c "niri").keyboardNext or "" == "niri msg action switch-layout-next") "keyboardNext ${(ccOf c "niri").keyboardNext or "<none>"}";
      "niri: workspaces on-click is activate" = chk (bar."niri/workspaces".on-click == "activate") "on-click: ${bar."niri/workspaces".on-click or "<none>"}";
      "niri: unit bound to niri.service" = chk (svc.Install.WantedBy == [ "niri.service" ] && svc.Unit.PartOf == [ "niri.service" ] && svc.Unit.After == [ "niri.service" ]) "WantedBy ${toString svc.Install.WantedBy}";
    };

  driftwmChecks = c:
    let
      bars = barsOf c "driftwm";
      bar = lib.head bars;
      svc = svcOf c "driftwm";
      exec = bar."custom/window".exec or "";
    in
    barCommon c "driftwm" bars // {
      "driftwm: single bar" = chk (builtins.length bars == 1) "expected one bar, got ${toString (builtins.length bars)}";
      "driftwm: left is the window title only, center the clock" = chk (bar.modules-left == [ "custom/window" ] && bar.modules-center == [ "clock" ]) "left ${toString bar.modules-left}, center ${toString bar.modules-center}";
      "driftwm: keyboardNext switches layout via driftwm msg" = chk ((ccOf c "driftwm").keyboardNext or "" == "driftwm msg action switch-layout next") "keyboardNext ${(ccOf c "driftwm").keyboardNext or "<none>"}";
      "driftwm: title module polls state and focus for its own monitor, fallback user@host" = chk (has "driftwm msg --json state" exec && has "driftwm msg --json focus" exec && has "--arg out \"$WAYBAR_OUTPUT_NAME\"" exec && has c.myconfig.constants.hostname exec && (bar."custom/window".interval or 0) > 0) "exec ${exec}";
      "driftwm: unit bound to driftwm.service" = chk (svc.Install.WantedBy == [ "driftwm.service" ] && svc.Unit.PartOf == [ "driftwm.service" ] && svc.Unit.After == [ "driftwm.service" ]) "WantedBy ${toString svc.Install.WantedBy}";
    };

  sharedModules = [ "custom/wifi" "custom/performance" "custom/coffee" "custom/notification" "pulseaudio" ];
  unifyWm = wm: v: builtins.fromJSON (builtins.replaceStrings [ "waybar-${wm}/" ] [ "waybar-WM/" ] (builtins.toJSON v));
  driftChecks = c:
    let
      hyp = lib.head (barsOf c "hyprland");
      others = map (n: { inherit n; bar = lib.head (barsOf c n); }) [ "niri" "mango" "driftwm" ];
      mismatch = get: lib.filter (w: get w.n w.bar != get "hyprland" hyp) others;
      drift = get: let bad = mismatch get; in chk (bad == [ ]) "differs from hyprland copy in: ${lib.concatMapStringsSep "," (w: w.n) bad}";
    in
    lib.listToAttrs
      (map
        (m: { name = "drift: ${m} identical across hyprland/niri/mango/driftwm"; value = drift (_: bar: bar.${m} or null); })
        sharedModules) // {
      "drift: clock differs only by the config path" = drift (wm: bar: unifyWm wm (bar.clock or null));
      "drift: cffi/shelf differs only by the config path" = drift (wm: bar: unifyWm wm (bar."cffi/shelf" or null));
      "drift: shelf.json identical across hyprland/niri/mango/driftwm" = drift (wm: _: shelfOf c wm);
      "drift: shelf.css identical across hyprland/niri/mango/driftwm" = drift (wm: _: textOf c (shelfCssKey wm));
      "drift: calendar.json identical across hyprland/niri/mango/driftwm" = drift (wm: _: calOf c wm);
      "drift: calendar.css identical across hyprland/niri/mango/driftwm" = drift (wm: _: textOf c (calCssKey wm));
      "drift: custom/control-center differs only by the config path" = drift (wm: bar: unifyWm wm (bar."custom/control-center" or null));
      "drift: control-center.json differs only in the keyboard keys" = drift (wm: _: removeAttrs (ccOf c wm) [ "keyboardState" "keyboardNext" "layouts" ]);
      "drift: control-center.css identical across hyprland/niri/mango/driftwm" = drift (wm: _: textOf c (ccCssKey wm));
    };

  offWarning = wm: title: "waybar-${wm} is enabled but ${title} is not: you may want to set programs.waybar-${wm}.enable = false.";
  barWarnings = c: sorted (lib.filter (lib.hasPrefix "waybar-") (hmOf c).warnings);
  warningChecks = c:
    let want = lib.optional (!c.myconfig.programs.mango.enable) (offWarning "mango" "Mango");
    in {
      "warnings: only bars whose window manager is off warn" = chk (barWarnings c == want) "got ${builtins.toJSON (barWarnings c)}, want ${builtins.toJSON want}";
    };

  kdeOnlyChecks =
    let
      c = kdeOnly.config;
      want = sorted [
        (offWarning "hyprland" "Hyprland")
        (offWarning "niri" "Niri")
        (offWarning "mango" "Mango")
        (offWarning "driftwm" "driftwm")
      ];
      system = lib.filter (has "waybar-") c.warnings;
      services = lib.filter (lib.hasPrefix "waybar") (builtins.attrNames (hmOf c).systemd.user.services);
      files = lib.filter (lib.hasPrefix "waybar") (builtins.attrNames (hmOf c).xdg.configFile);
    in
    {
      "fixture has KDE only and all four waybars enabled" = chk (c.myconfig.programs.kde.enable && lib.all (wm: !c.myconfig.programs.${wm}.enable && c.myconfig.programs."waybar-${wm}".enable) wms) "fixture not as described";
      "exactly the four waybar warnings" = chk (barWarnings c == want) "got ${builtins.toJSON (barWarnings c)}";
      "all four reach the system warnings" = chk (lib.length system == 4 && lib.all (w: lib.any (lib.hasSuffix w) system) want) "got ${builtins.toJSON system}";
      "system toplevel still evaluates" = chk (builtins.tryEval (builtins.seq c.system.build.toplevel.drvPath true)).success "toplevel throws";
      "no waybar user service" = chk (services == [ ]) "services: ${toString services}";
      "no waybar config file" = chk (files == [ ]) "files: ${toString files}";
    };

  perVariant = _name: c:
    let
      hasMango = c.myconfig.programs.mango.enable;
      mangoMons = c.myconfig.programs.mango.monitors;
    in
    hyprlandChecks c // niriChecks c // driftwmChecks c // warningChecks c
    // (if hasMango then mangoChecks c mangoMons // driftChecks c else { "mango: waybar absent when mango disabled" = chk (textOf c (cfgKey "mango") == null) "mango waybar config generated without mango"; });

  results = lib.mapAttrs perVariant variants // { fixture-kde-only = kdeOnlyChecks; waybar-panel = openerChecks; };

  alwaysPkgs = [ "waybar-panel" "btop" "networkmanager" "networkmanagerapplet" "pavucontrol" "wireplumber" "xdg-utils" ];
  bluetoothPkgs = [ "blueman" "bluez" ];
  swayncPkg = "swaynotificationcenter";
  swayncPkgs = [ swayncPkg ];

  aloneHost = wm: bluetooth: swaync: waybar: fx.mkNixos [{
    myconfig.programs = lib.genAttrs wms (w: { enable = mk (w == wm); }) // { "waybar-${wm}".enable = mk waybar; };
    myconfig.bluetooth.enable = mk bluetooth;
    myconfig.services.swaync.enable = mk swaync;
    myconfig.services.coffee.enable = mk false;
    myconfig.services.airplane.enable = mk false;
  }];
  countIn = host: name: lib.count (p: (p.outPath or null) == (if name == swayncPkg then panels.swaync else if name == "waybar-panel" then panels.opener else host.pkgs.${name}).outPath) (hmOf host.config).home.packages;

  # Counted against the same host without this waybar, so packages other modules install do not pass the check.
  aloneChecks = wm: bluetooth: swaync:
    let
      on = aloneHost wm bluetooth swaync true;
      off = aloneHost wm bluetooth swaync false;
      label = "${wm} alone (bluetooth ${lib.boolToString bluetooth}, swaync ${lib.boolToString swaync})";
      added = name: countIn on name - countIn off name;
      wanted = alwaysPkgs ++ lib.optionals bluetooth bluetoothPkgs ++ lib.optionals swaync swayncPkgs;
      unwanted = lib.subtractLists wanted (alwaysPkgs ++ bluetoothPkgs ++ swayncPkgs);
    in
    {
      "${label}: fixture runs only this waybar, the off twin none" = chk (lib.all (w: on.config.myconfig.programs.${w}.enable == (w == wm) && (textOf on.config (cfgKey w) != null) == (w == wm) && textOf off.config (cfgKey w) == null) wms) "fixture not isolated";
      "${label}: the waybar installs everything it runs in home.packages" = allOk (lib.filter (n: added n < 1) wanted) "not installed by the waybar";
      "${label}: the waybar installs nothing for a disabled feature" = allOk (lib.filter (n: added n != 0) unwanted) "installed although disabled";
    }
    // lib.optionalAttrs swaync {
      "${label}: with the bar off swaync still installs waybar-panel for the shortcut" = chk (openerIn off.config) "waybar-panel not installed";
      "${label}: only the patched swaync is in home.packages" = chk (swayncIn on.config != [ ] && lib.all (p: p.outPath == panels.swaync.outPath) (swayncIn on.config)) "home.packages ${toString (map (p: noCtx p.outPath) (swayncIn on.config))}";
    };

  packages = lib.foldl' (a: v: a // v) { } (lib.concatMap (wm: [ (aloneChecks wm true false) (aloneChecks wm false true) ]) wms);

  snippets = lib.foldl' (acc: v: acc // v) { } (lib.mapAttrsToList
    (name: c:
      lib.foldl' (a: wm: let b = barsOf c wm; in if b == null then a else a // snippetsOf "${name}/${wm}" b) { } wms)
    variants);

  panelKeys = [ "keyboardState" "keyboardNext" "weather" "weatherOpen" "micToggle" "bluetoothOpen" "airplaneMenu" "bluetoothToggle" "suspend" "reboot" "poweroff" ];
  panelSnippets = lib.foldl' (acc: v: acc // v) { } (lib.mapAttrsToList
    (name: c: lib.listToAttrs (lib.concatMap
      (wm: lib.concatMap (k: let v = (ccOf c wm).${k} or null; in lib.optional (builtins.isString v) { name = "${name}/${wm}/panel.${k}"; value = v; }) panelKeys)
      wms))
    variants);

  jsonTexts = lib.foldl' (acc: v: acc // v) { } (lib.mapAttrsToList
    (name: c: lib.listToAttrs (lib.concatMap
      (wm: lib.concatMap (f: let t = textOf c f.key; in lib.optional (t != null) { name = "${name}/${wm}${f.suffix}"; value = t; })
        [{ key = cfgKey wm; suffix = ""; } { key = ccJsonKey wm; suffix = "/panel"; } { key = calJsonKey wm; suffix = "/calendar"; }])
      wms))
    variants);

  titleExec = (lib.head (barsOf full.config "driftwm"))."custom/window".exec;
  title = {
    exec = builtins.unsafeDiscardStringContext titleExec;
    filterDrv = lib.head (lib.filter (lib.hasSuffix "driftwm-window-title.jq.drv") (builtins.attrNames (builtins.getContext (hmOf full.config).xdg.configFile.${cfgKey "driftwm"}.text)));
    userHost = builtins.head (lib.drop 1 (lib.splitString "echo \"" (builtins.unsafeDiscardStringContext titleExec)));
  };

  calendarDrvs = lib.genAttrs wms (wm: lib.head (lib.filter (lib.hasSuffix "-waybar-calendar.drv") (builtins.attrNames (builtins.getContext (hmOf full.config).xdg.configFile.${cfgKey wm}.text))));

  sample = [ "name:^DP-9$,width:1,height:1,refresh:60,x:0,y:0,scale:1" "name:eDP-1,width:1" ];
  control = {
    "calendar matchers reject another bar, a plain start, a bare stop and a tooltip clock" = chk
      (
        let
          bar = "/nix/store/a-waybar-panel/bin/waybar-panel";
          good = "${bar} toggle calendar /nix/store/b-waybar-calendar/bin/waybar-calendar toggle ${calArgs "niri"}";
          clock = { format = "<span color='#aabbcc'>x</span> {:%d %b | %I:%M %p}"; format-alt = "<span color='#aabbcc'>x</span> {:%I:%M %p}"; locale = full.config.myconfig.constants.mainLocale; tooltip = false; on-click = "${bar} close"; };
        in
        calClick "niri" good && !(calClick "mango" good) && !(calClick "niri" "waybar-calendar toggle ${calArgs "niri"}")
        && !(isCalStop "pkill waybar")
        && clockQuiet clock && !(clockQuiet (removeAttrs clock [ "tooltip" ])) && !(clockQuiet (clock // { tooltip-format = "x"; })) && !(clockQuiet (clock // { calendar = { }; }))
        && clockUntouched full.config clock && !(clockUntouched full.config (clock // { on-click = "x"; })) && !(clockUntouched full.config (removeAttrs clock [ "on-click" ])) && !(clockUntouched full.config (clock // { format-alt-click = "click-right"; })) && !(clockUntouched full.config (clock // { format-alt = "{:%H:%M}"; })) && !(clockUntouched full.config (clock // { locale = "xx"; }))
      ) "matcher too loose";
    "panel checks cover both swaync states" = chk (swayncOn full.config && !(swayncOn bare.config)) "swaync gate not covered";
    "click collector catches a bypassing command, another key and a missing one" = chk
      (
        let got = clicksOf { "custom/x" = { on-click = "pavucontrol"; on-click-middle = "y"; on-scroll-up = "z"; format = "f"; }; layer = "top"; };
        in got == { "custom/x on-click" = "pavucontrol"; "custom/x on-click-middle" = "y"; }
          && clickDiff { "custom/x on-click" = "${wp} close"; "clock on-click" = "a"; } got == [ "clock on-click" "custom/x on-click" "custom/x on-click-middle" ]
          && clickDiff got got == [ ]
      ) "collector too loose";
    "panel name parser reads bar commands, json and niri argv, and panel.sh's list" = chk (toggledIn "a/waybar-panel toggle volume x; waybar-panel\" \"toggle\" \"notifications\"; waybar-panel close; waybar-panel toggle airplane-menu y" == [ "volume" "notifications" "airplane-menu" ] && lib.length panelList == 9) "got ${toString panelList}";
    "patched-swaync detector rejects the stock package" = chk (!(isPatchedSwaync full.pkgs.swaynotificationcenter)) "stock swaync counted as patched";
    "the terminal fixture differs from the default terminal" = chk (ownTempHost.config.myconfig.constants.terminal.name != full.config.myconfig.constants.terminal.name && lib.all (wm: perfClick "test-terminal" (noCtx ((perfOf ownTempHost.config wm).on-click or ""))) wms) "click ignores constants.terminal.name";
    "custom/performance is the same module under another hostname" = chk (full.config.myconfig.constants.hostname != bare.config.myconfig.constants.hostname && lib.all (wm: perfOf full.config wm == perfOf bare.config wm && perfOf full.config wm != { }) wms) "module depends on the hostname, or the fixtures share one";
    "performance.py and its definition name no host or machine type" = chk (perfNix != "" && has "performance.py" perfNix && hostRefs perfSrc == [ ] && hostRefs perfNix == [ ]) "found: ${toString (hostRefs perfSrc ++ hostRefs perfNix)}";
    "pulseaudio tooltip matcher rejects missing, stale or reordered hints" = chk
      (
        let tip = hints: { tooltip-format = "{desc} {volume}%${hints}"; on-click = "/x/bin/pavucontrol"; };
        in audioTip (tip audioHints)
          && !(audioTip (tip "\nClick to open the volume mixer\nScroll to change the volume by 5%"))
          && !(audioTip (tip "\nClick to open the volume mixer\nRight click to mute or unmute\nScroll to change the volume"))
          && !(audioTip (tip "\nRight click to mute or unmute\nClick to open the volume mixer\nScroll to change the volume by 5%"))
          && !(audioTip (removeAttrs (tip audioHints) [ "on-click" ]))
      ) "matcher too loose";
    "pulseaudio control matcher rejects other commands and steps" = chk
      (
        let
          wpctl = "/nix/store/abc-wireplumber-1/bin/wpctl";
          close = "/nix/store/abc-waybar-panel/bin/waybar-panel close; ";
          good = { on-click-right = "${close}${wpctl} set-mute @DEFAULT_AUDIO_SINK@ toggle"; scroll-step = 5; };
        in
        audioControls good
        && lib.all (cmd: !(audioControls (good // { on-click-right = cmd; }))) [ "${close}wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle" "${wpctl} set-mute @DEFAULT_AUDIO_SINK@ toggle" "${close}${wpctl} set-mute @DEFAULT_AUDIO_SOURCE@ toggle" "${close}${wpctl} set-mute @DEFAULT_AUDIO_SINK@ 1" ]
        && !(audioControls (good // { scroll-step = 1; }))
        && !(audioControls (removeAttrs good [ "scroll-step" ]))
        && !(audioControls (removeAttrs good [ "on-click-right" ]))
      ) "matcher too loose";
    "host reference detector bites" = chk (hostRefs "if socket.gethostname() == 'x':" != [ ] && hostRefs "exec = lib.optional isLaptop" == [ "isLaptop" ]) "detector missed a host conditional";
    "cpuHotTemp defaults to 90 on every waybar and reaches its exec" = chk (lib.all (wm: hotOpt full.config wm == 90 && perfHot ((perfOf full.config wm).exec or "") == 90) wms) "got ${toString (map (hotOpt full.config) wms)}";
    "with the sensor panel every waybar passes the panel's limit and sensors, not cpuHotTemp" = chk (lib.all (wm: let e = (perfOf panelHost.config wm).exec or ""; in has "--cpu-limit=83" e && has "--cpu-sensor=k10temp/Tctl" e && has "--gpu-pci=0000:03:00.0" e && has "--cpu-liquid=nct6687/SMBus 1" e && has "--gpu-liquid=nct6687/SMBus 0" e && !(has "--cpu-hot" e)) wms) "execs: ${lib.concatMapStringsSep "; " (wm: (perfOf panelHost.config wm).exec or "none") wms}";
    "configured disks reach every waybar, none by default" = chk (lib.all (wm: has "--disks=[{\"label\":\"Games\",\"path\":\"/mnt/data/games\",\"temperature\":true}]" ((perfOf diskHost.config wm).exec or "") && !(has "--disks" ((perfOf full.config wm).exec or ""))) wms) "execs: ${lib.concatMapStringsSep "; " (wm: (perfOf diskHost.config wm).exec or "none") wms}";
    "every waybar passes the tooltip colours" = chk (lib.all (wm: let e = (perfOf full.config wm).exec or ""; in lib.all (n: has "--color-${n}=#" e) [ "ok" "warn" "hot" "busy" "bg" ]) wms) "execs: ${lib.concatMapStringsSep "; " (wm: (perfOf full.config wm).exec or "none") wms}";
    "each waybar passes its own cpuHotTemp, not another one's" = chk (lib.all (wm: perfHot ((perfOf ownTempHost.config wm).exec or "") == ownTemps.${wm}) wms) "execs: ${lib.concatMapStringsSep "; " (wm: (perfOf ownTempHost.config wm).exec or "none") wms}";
    "performance exec and click matchers reject other commands" = chk (perfHot "python3 performance.py --cpu-hot 90" == null && perfHot "/nix/store/a-python3-3/bin/python3 /nix/store/b-performance.py" == null && perfClick "kitty" "/nix/store/a-waybar-panel/bin/waybar-panel toggle performance kitty -e /nix/store/a-waybar-panel/bin/waybar-panel run performance /nix/store/a-btop-1/bin/btop" && !(perfClick "foot" "/nix/store/a-waybar-panel/bin/waybar-panel toggle performance kitty -e /nix/store/a-waybar-panel/bin/waybar-panel run performance /nix/store/a-btop-1/bin/btop") && !(perfClick "kitty" "kitty -e /nix/store/a-btop-1/bin/btop")) "matcher too loose";
    "monitor name parser strips anchors" = chk (monitorNames sample == [ "DP-9" "eDP-1" ]) "got ${toString (monitorNames sample)}";
    "widget checks are not vacuous: a variant enables airplane, coffee and bluetooth, one none" = chk (airplaneOn full.config && coffeeOn full.config && full.config.myconfig.bluetooth.enable && !(airplaneOn bare.config) && !(coffeeOn bare.config) && !bare.config.myconfig.bluetooth.enable) "fixtures do not cover both sides";
    "a variant separates the swaync and bluetooth gates" = chk (swayncOn noMonitors.config && !noMonitors.config.myconfig.bluetooth.enable) "no variant with swaync on and bluetooth off";
    "both hyprland keyboard branches are covered" = chk (full.config.myconfig.programs.waybar-hyprland.keyboardName != "" && bare.config.myconfig.programs.waybar-hyprland.keyboardName == "") "keyboardName fixtures not distinct";
    "power command matcher rejects other verbs and tools" = chk (isSystemctl "reboot" "/nix/store/abc-systemd-1/bin/systemctl reboot" && !(isSystemctl "reboot" "/nix/store/abc-systemd-1/bin/systemctl poweroff") && !(isSystemctl "reboot" "reboot") && !(isSystemctl "suspend" "/nix/store/abc-systemd-1/bin/systemctl suspend -i")) "matcher too loose";
    "stray power detector bites" = chk (strayPower { micToggle = "loginctl poweroff"; suspend = "x"; weather = "curl"; } == [ "micToggle" ]) "detector missed a stray verb";
    "bar_state and color parsers read the python source" = chk (barStates "def bar_state(a):\n return \"x\"\ndef layout_label():\n return \"y\"" == [ "x" ] && lib.length (barStates ccSrc) == 4 && panelColors "a \"base0A\" b" == [ "base0A" ]) "parser mismatch: ${toString (barStates ccSrc)}";
    "undefined css color detector bites" = chk (lib.subtractLists (cssDefs "@define-color a #000000;") (cssRefs "@define-color a #000000; x { color: @b; }") == [ "b" ]) "detector missed @b";
    "script signal parser reads AIRPLANE_SIGNAL" = chk (scriptSignal "a=1\nAIRPLANE_SIGNAL=9\nb=2" == 9 && scriptSignal "x=1" == null) "parser mismatch";
    "script mode parser reads the echoed alt values" = chk (scriptModes "case x in\n a) echo online ;;\n *) echo airplane\n" == [ "airplane" ]) "mode parser mismatch";
    "the panel handles every non-online mode the airplane script prints" = chk (lib.length (scriptModes airplaneSrc) == 3 && lib.all (m: has "\"${m}\"" ccSrc) (scriptModes airplaneSrc)) "modes ${toString (scriptModes airplaneSrc)} not all in control-center.py";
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
  inherit results control packages title calendarDrvs;
  snippets = snippets // panelSnippets;
  json-texts = jsonTexts;
}
