let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else throw "FLAKE_ROOT is not set";
  flake = builtins.getFlake "path:${flakeRoot}";
  lib = flake.inputs.nixpkgs.lib;
  fx = import ../../lib/fixture-host.nix flake;

  mk = lib.mkForce;
  over = lib.mkOverride 10;
  base = {
    myconfig.programs.driftwm.enable = mk true;
    myconfig.constants = {
      terminal = mk { name = "kitty"; };
      browser = mk "firefox";
      editor = mk "nvim";
      fileManager = mk "yazi";
      terminalApps = mk [ "nvim" "yazi" ];
      keyboardLayout = mk "ch,us";
      keyboardVariant = mk "de,intl";
      screenshots = mk "$HOME/Shots";
    };
    myconfig.constants.wallpapers = mk [{ targetMonitor = "*"; wallpaperURL = "https://example.invalid/a.jpg"; wallpaperSHA256 = "0w7699lvxsvflxzb0xzml3cph6fgnl8pn707822jrdsh8h8lnpxa"; }];
    myconfig.programs.driftwm = {
      disabledOutputs = mk [ "HDMI-A-9" ];
      execOnce = mk [ "extra-autostart" ];
      startupApps = mk [
        { command = "app-one"; appId = "^one$"; x = 10; y = -20; width = 300; height = 200; }
        { command = "app-two"; }
      ];
      startupCameras = mk [{ output = "DP-2"; x = -2200; y = 0; }];
    };
  };
  host = fx.mkNixos [ base ];
  twin = m: (host.extendModules { modules = [ m ]; }).config;

  hm = c: c.home-manager.users.${c.myconfig.constants.user};
  wm = c: (hm c).wayland.windowManager.driftwm;
  binds = c: (wm c).settings.keybindings;
  autostart = c: (wm c).settings.autostart;
  strip = builtins.unsafeDiscardStringContext;

  c = host.config;
  gui = twin { myconfig.constants.editor = over "code"; myconfig.constants.fileManager = over "dolphin"; };
  extra = twin { myconfig.programs.driftwm.extraBinds = { "mod+b" = "exec other-browser"; "mod+y" = "exec extra"; }; };
  termCmd = twin { myconfig.programs.driftwm.terminalCommand = over "kitty -o a=b"; };
  tuned = twin { myconfig.programs.driftwm.extraSettings = { decorations.border_width = 7; input.trackpad.natural_scroll = false; }; };
  noShellTools = twin { myconfig.programs.vicinae.enable = over false; myconfig.programs.swayosd.enable = over false; };
  withShellTools = twin { myconfig.programs.vicinae.enable = over true; myconfig.programs.swayosd.enable = over true; };
  noStartup = twin { myconfig.programs.driftwm.startupApps = over [ ]; myconfig.programs.driftwm.startupCameras = over [ ]; };
  skwd = twin { myconfig.programs.skwdWall.enable = over true; };
  clickfinger = twin { myconfig.programs.driftwm.touchpadClickfingerBehavior = over true; };
  buttons = twin { myconfig.programs.driftwm.touchpadClickfingerBehavior = over false; };

  chk = cond: msg: if cond then "ok" else "FAIL: ${msg}";
  show = builtins.toJSON;
  appBinds = cfg: map (k: (binds cfg).${k} or null) [ "mod+return" "mod+b" "mod+f" "mod+c" ];
  has = lib.hasInfix;
  count = pred: l: lib.length (lib.filter pred l);
  isStartup = a: builtins.match "/nix/store/[^ ]+/bin/driftwm-startup /nix/store/[^ ]+-driftwm-startup\\.json" (strip a) != null;
  isPolkit = a: builtins.match ".*polkit.*agent.*" (lib.toLower (strip a)) != null;
  isCapsOsd = a: has "/bin/driftwm-caps-osd" (strip a);
  isWallpaperd = a: has "wallpaperd" (strip a);
  shellBinds = [ "mod+a" "mod+shift+a" "mod+period" "mod+v" ];
  clickMethod = cfg: (wm cfg).settings.input.trackpad.click_method or null;

  checks = {
    "terminal editor and file manager are wrapped in the terminal" =
      chk (appBinds c == [ "exec kitty" "exec firefox" "exec kitty --class yazi -e yazi" "exec kitty --class nvim -e nvim" ]) "got ${show (appBinds c)}";
    "GUI editor and file manager are executed directly" =
      chk (appBinds gui == [ "exec kitty" "exec firefox" "exec dolphin" "exec code" ]) "got ${show (appBinds gui)}";
    "terminalCommand replaces the terminal of all three terminal keys" =
      chk (appBinds termCmd == [ "exec kitty -o a=b" "exec firefox" "exec kitty -o a=b --class yazi -e yazi" "exec kitty -o a=b --class nvim -e nvim" ]) "got ${show (appBinds termCmd)}";
    "taste settings are left to the hosts, extraSettings merges them in" =
      let s = (wm c).settings; t = (wm tuned).settings; in
      chk
        (!(s ? focus_follows_mouse) && !(s ? session) && !(s.input ? trackpad) && !(s.decorations ? border_width)
          && t.decorations.border_width == 7 && t.decorations ? border_color && !t.input.trackpad.natural_scroll && t.input ? keyboard) "module ${show s.decorations}, merged ${show t.decorations}";
    "the picker is the build that honours the output transform" =
      chk (builtins.match "spawn /nix/store/[^ ]+/bin/hyprpicker -an" (strip (binds c)."mod+shift+p") != null) "got ${strip (binds c)."mod+shift+p"}";
    "extraBinds add keys and override ours" =
      chk ((binds extra)."mod+b" == "exec other-browser" && (binds extra)."mod+y" == "exec extra" && !((binds c) ? "mod+y")) "mod+b ${(binds extra)."mod+b"}";
    "without vicinae and swayosd: no launcher keys, media keys use wpctl/playerctl" =
      let b = binds noShellTools; in
      chk (lib.all (k: !(b ? ${k})) shellBinds && lib.hasPrefix "spawn-locked wpctl " b.XF86AudioRaiseVolume && lib.hasPrefix "spawn-locked playerctl " b.XF86AudioPlay && count isCapsOsd (autostart noShellTools) == 0) "binds ${show (lib.filter (k: b ? ${k}) shellBinds)}, volume ${b.XF86AudioRaiseVolume or "none"}";
    "with vicinae and swayosd: launcher keys and swayosd media keys" =
      let b = binds withShellTools; in
      chk (lib.all (k: has "vicinae" (b.${k} or "")) shellBinds && lib.hasPrefix "spawn-locked swayosd-client " b.XF86AudioRaiseVolume && !(b ? Caps_Lock) && count isCapsOsd (autostart withShellTools) == 1) "volume ${b.XF86AudioRaiseVolume or "none"}";
    "mod+delete locks through logind (hypridle owns the locker)" =
      chk ((binds c)."mod+delete" == "spawn loginctl lock-session") "got ${(binds c)."mod+delete" or "none"}";
    "exactly one polkit agent in autostart" =
      chk (count isPolkit (autostart c) == 1) "got ${show (map strip (autostart c))}";
    "home-manager gnome-keyring stays off (one Secret Service, the NixOS one)" =
      chk (!(hm c).services.gnome-keyring.enable) "HM starts a second gnome-keyring";
    "home-manager installs no session units or portals of its own" =
      chk (!(wm c).systemd.enable && (wm c).extraPortals == [ ]) "systemd ${show (wm c).systemd.enable}, ${toString (lib.length (wm c).extraPortals)} portals";
    "autostart runs the wallpaper supervisor, then execOnce, then the startup script" =
      let
        a = map strip (autostart c);
        index = pred: let hits = lib.filter (i: pred (builtins.elemAt a i)) (lib.range 0 (lib.length a - 1)); in if hits == [ ] then -1 else lib.head hits;
        w = index isWallpaperd;
        e = index (x: x == "extra-autostart");
        s = index isStartup;
      in
      chk (w >= 0 && e > w && s > e && s == lib.length a - 1) "got ${show a}";
    "skwdWall on: no wallpaperd in autostart" =
      chk (count isWallpaperd (autostart skwd) == 0 && count isStartup (autostart skwd) == 1) "got ${show (map strip (autostart skwd))}";
    "no startup apps and cameras: no startup script" =
      chk (count isStartup (autostart noStartup) == 0 && count isPolkit (autostart noStartup) == 1) "got ${show (map strip (autostart noStartup))}";
    "disabled outputs are switched off with wlr-randr" =
      chk (count (a: builtins.match "/nix/store/[^ ]+/bin/wlr-randr --output HDMI-A-9 --off" (strip a) != null) (autostart c) == 1) "got ${show (map strip (autostart c))}";
    "the background is left to the wallpaper supervisor" =
      chk ((wm c).settings.background.type == "none") "background ${show (wm c).settings.background}";
    "keyboard and screenshot folder come from the constants" =
      let s = (wm c).settings; in
      chk (s.input.keyboard.layout == "ch,us" && s.input.keyboard.variant == "de,intl" && has "Shots" s.env.XDG_SCREENSHOTS_DIR && s.env.XDG_SCREENSHOTS_DIR == c.myconfig.constants.screenshotsAbs) "keyboard ${show s.input.keyboard}, dir ${s.env.XDG_SCREENSHOTS_DIR}";
    "touchpadClickfingerBehavior maps to click_method, unset leaves the libinput default" =
      chk (clickMethod c == null && clickMethod clickfinger == "clickfinger" && clickMethod buttons == "button_areas") "got ${show [ (clickMethod c) (clickMethod clickfinger) (clickMethod buttons) ]}";
    "the build validates the generated config (driftwm --check-config)" =
      chk ((wm c).checkConfig && (wm c).package != null) "checkConfig off or no package";
  };

  startupLine = lib.findFirst isStartup "" (autostart c);
in
{
  inherit checks;
  results = lib.mapAttrs (_: v: let t = builtins.tryEval v; in if t.success then t.value else "FAIL: eval error") checks;
  startupConfigDrv = lib.head (lib.filter (lib.hasSuffix "-driftwm-startup.json.drv") (builtins.attrNames (builtins.getContext startupLine)));
}
