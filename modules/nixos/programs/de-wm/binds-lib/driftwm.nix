{ lib }:
let
  cmdLib = import ./cmd.nix { inherit lib; };
in
{ constants, shell, terminalCommand ? null }:
let
  term = if terminalCommand != null then terminalCommand else constants.terminal.name;
  inherit (constants) browser editor fileManager;
  smartLaunch =
    app: if builtins.elem app constants.terminalApps then "${term} --class ${app} -e ${app}" else app;

  s = field: shell.${field} or null;
  optBind = field: key: action: lib.optionalAttrs (s field != null) { ${key} = "${action} ${cmdLib.asLine (s field)}"; };
  spawn = field: key: optBind field key "spawn";
  locked = field: key: optBind field key "spawn-locked";
in
lib.mergeAttrsList [
  {
    "mod+return" = "exec ${term}";
    "mod+b" = "exec ${browser}";
    "mod+f" = "exec ${smartLaunch fileManager}";
    "mod+c" = "exec ${smartLaunch editor}";

    "mod+delete" = "spawn ${cmdLib.asLine (s "lock")}";
    "mod+shift+delete" = "quit";
    "mod+shift+c" = "close-window";
    "mod+shift+r" = "reload-config";
    "mod+alt+n" = "switch-layout next";

    # Upstream canvas actions whose default keys are taken above
    "mod+h" = "home-toggle";
    "mod+g" = "center-window";
    "mod+m" = "toggle-fullscreen";
    "mod+shift+m" = "maximize-window-snapped";
    "mod+shift+e" = "zoom-to-fit-snapped";
    # Upstream launcher (fuzzel/swaylock) keys, unused here
    "mod+d" = "none";
    "mod+l" = "none";
  }
  (spawn "launcher" "mod+a")
  (spawn "menu" "mod+shift+a")
  (spawn "picker" "mod+shift+p")
  (spawn "notifications" "mod+n")
  (spawn "emoji" "mod+period")
  (spawn "clipboard" "mod+v")
  (spawn "barReload" "mod+alt+w")
  (spawn "barToggle" "mod+shift+w")
  (spawn "screenshotScreen" "mod+ctrl+3")
  (spawn "screenshotScreen" "Print")
  (spawn "screenshotArea" "mod+ctrl+4")
  (spawn "screenshotArea" "shift+Print")
  (spawn "brightnessUp" "mod+bracketright")
  (spawn "brightnessDown" "mod+bracketleft")
  (locked "volumeUp" "XF86AudioRaiseVolume")
  (locked "volumeDown" "XF86AudioLowerVolume")
  (locked "volumeMute" "XF86AudioMute")
  (locked "micMute" "XF86AudioMicMute")
  (locked "brightnessUp" "XF86MonBrightnessUp")
  (locked "brightnessDown" "XF86MonBrightnessDown")
  (locked "kbdBrightnessUp" "XF86KbdBrightnessUp")
  (locked "kbdBrightnessDown" "XF86KbdBrightnessDown")
  (locked "mediaPlay" "XF86AudioPlay")
  (locked "mediaPlay" "XF86AudioPause")
  (locked "mediaNext" "XF86AudioNext")
  (locked "mediaPrev" "XF86AudioPrev")
  (locked "mediaStop" "XF86AudioStop")
]
