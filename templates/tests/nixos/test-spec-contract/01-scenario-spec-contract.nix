# Specialization contract scenario.
# Evaluates a fake host with only the modules that specializations touch, then
# reads each specialization's config to verify lib.mkForce overrides landed.
#
# All checks return "ok" or "FAIL: <detail>" for use with nix eval --raw.
#
# Usage:
#   nix eval --raw --impure --file this.nix --attr check-<name>
let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else toString ../../../..;
  flake = builtins.getFlake "path:${flakeRoot}";
  src = /. + builtins.unsafeDiscardStringContext flake.outPath;
  denix = flake.inputs.denix;
  lib = flake.inputs.nixpkgs.lib;

  nixosPaths = [
    # x86_64 platform override + home-manager base + stylix stub
    (src + "/templates/tests/nixos/test-spec-contract/shared/nixos-extra-x86_64")

    # Core infrastructure
    (src + "/modules/nixos/toplevel/home-manager.nix")
    (src + "/modules/nixos/config/constants-nixos.nix")
    (src + "/modules/common/config/constants.nix")
    (src + "/modules/common/config/fonts.nix")
    (src + "/modules/common/programs/shells/nix-alias-browser.nix")
    (src + "/modules/nixos/toplevel/nix-nixos.nix")
    (src + "/modules/common/themes/catppuccin.nix")
    (src + "/modules/nixos/toplevel/common-configuration-nixos.nix")
    (src + "/modules/nixos/toplevel/user-nixos.nix")
    (src + "/modules/nixos/toplevel/mime.nix")

    # WM enable options - specs reference myconfig.programs.*.enable on all of these
    (src + "/modules/nixos/toplevel/hyprland.nix")
    (src + "/modules/nixos/toplevel/niri.nix")
    (src + "/modules/nixos/toplevel/mango.nix")
    (src + "/modules/nixos/toplevel/driftwm.nix")
    (src + "/modules/nixos/toplevel/gnome.nix")
    (src + "/modules/nixos/toplevel/kde.nix")
    (src + "/modules/nixos/toplevel/cosmic.nix")

    # Hyprland DE modules (needed for monitors/execOnce/windowRules options)
    (src + "/modules/nixos/programs/de-wm/hyprland/hyprland-main.nix")
    (src + "/modules/nixos/programs/de-wm/hyprland/hyprland-binds.nix")

    # Waybar (home spec forces waybar-hyprland.waybarWorkspaceIcons)
    (src + "/modules/nixos/programs/waybar/hyprland/waybar-hyprland.nix")

    # Niri DE modules (school/home specs reference niri.execOnce, niri.outputs)
    (src + "/modules/nixos/programs/de-wm/niri/niri-main.nix")
    (src + "/modules/nixos/programs/de-wm/niri/niri-binds.nix")

    # Mango DE modules (school/home specs reference mango.execOnce, mango.monitors)
    (src + "/modules/nixos/programs/de-wm/mango/mango-main.nix")
    (src + "/modules/nixos/programs/de-wm/mango/mango-binds.nix")

    # Driftwm DE modules (deep-focus sets driftwm.startupApps/startupCameras)
    (src + "/modules/nixos/programs/de-wm/driftwm/driftwm-main.nix")

    # Gnome DE modules (secure-travel forces gnome.enable = true)
    (src + "/modules/nixos/programs/de-wm/gnome/gnome-main.nix")
    (src + "/modules/nixos/programs/de-wm/gnome/gnome-binds.nix")

    # KDE DE modules (entertainment forces kde.enable = true; plasma-manager HM options)
    (src + "/modules/nixos/programs/de-wm/kde/kde-main.nix")
    (src + "/modules/nixos/programs/de-wm/kde/kde-desktop.nix")
    (src + "/modules/nixos/programs/de-wm/kde/kde-files.nix")
    (src + "/modules/nixos/programs/de-wm/kde/kde-inputs.nix")
    (src + "/modules/nixos/programs/de-wm/kde/kde-krunner.nix")
    (src + "/modules/nixos/programs/de-wm/kde/kde-kscreenlocker.nix")
    (src + "/modules/nixos/programs/de-wm/kde/kde-panels.nix")

    # Custom shells (the specialisations set their enable options)
    (src + "/modules/nixos/programs/shells/caelestia-main.nix")
    (src + "/modules/nixos/programs/shells/noctalia-main.nix")

    # Programs whose enable options specs override
    (src + "/modules/common/programs/claude-code.nix")
    (src + "/modules/common/programs/codex.nix")
    (src + "/modules/common/programs/agent-reach.nix")
    (src + "/modules/common/programs/headroom.nix")
    (src + "/modules/common/programs/herdr.nix")
    (src + "/modules/common/programs/uxplay.nix")
    (src + "/modules/common/programs/zen-browser.nix")
    (src + "/users/krit/common/programs/gui-programs/zen-browser/zen-browser.nix")
    (src + "/users/krit/common/programs/claude-code/claude-code-wrappers.nix")
    (src + "/modules/common/programs/fastfetch.nix")
    (src + "/modules/nixos/programs/claude-desktop.nix")
    (src + "/modules/nixos/programs/google-antigravity.nix")
    (src + "/modules/nixos/programs/appimages.nix")
    (src + "/modules/nixos/programs/flatpak.nix")
    (src + "/modules/nixos/programs/nix-alien.nix")
    (src + "/modules/nixos/programs/nix-ld.nix")

    # Options the ryoku specialisation forces off (real modules: a rename shows up as an eval error)
    (src + "/modules/nixos/services/impermanence.nix")
    (src + "/modules/nixos/services/audio.nix")
    (src + "/modules/nixos/toplevel/qt.nix")
    (src + "/modules/common/programs/shells/starship.nix")
    (src + "/modules/nixos/programs/swayosd.nix")
    (src + "/modules/nixos/programs/vicinae.nix")
    (src + "/modules/nixos/programs/walker.nix")
    (src + "/modules/nixos/programs/skwd-wall.nix")
    (src + "/modules/nixos/programs/waybar/mango/waybar-mango.nix")
    (src + "/modules/nixos/programs/waybar/niri/waybar-niri.nix")
    (src + "/modules/nixos/programs/waybar/driftwm/waybar-driftwm.nix")
    (src + "/modules/nixos/services/power/auto-cpufreq.nix")
    (src + "/modules/nixos/services/power/tlp.nix")

    # Services whose enable options specs override
    (src + "/modules/nixos/services/hypr/hypridle.nix")
    (src + "/modules/nixos/services/power/coffee.nix")
    (src + "/modules/nixos/services/airplane.nix")
    (src + "/modules/nixos/services/swaync.nix")
    (src + "/modules/common/services/tailscale.nix")
    (src + "/modules/nixos/toplevel/bluetooth.nix")
    (src + "/modules/nixos/services/localsend.nix")
    (src + "/users/krit/nixos/services/nas/smb.nix")
    (src + "/users/krit/nixos/services/nas/opencloud.nix")
    (src + "/users/krit/nixos/services/nas/ssh.nix")
    (src + "/users/krit/nixos/services/nas/borg-backup/borg-backup-desktop.nix")
    (src + "/users/krit/nixos/services/nas/borg-backup/borg-backup-laptop.nix")
    (src + "/users/krit/nixos/services/printing.nix")

    # Shell modules (used by safe-mode to force bash and by school initExtra)
    (src + "/modules/common/programs/shells/bash.nix")
    (src + "/modules/common/programs/shells/fish.nix")
    (src + "/modules/common/programs/shells/zsh.nix")
    (src + "/modules/common/programs/shells/npm.nix")

    # Global specializations
    (src + "/modules/nixos/specializations/deep-focus.nix")
    (src + "/modules/nixos/specializations/guest.nix")
    (src + "/modules/nixos/specializations/ryoku.nix")
    (src + "/modules/nixos/specializations/safe-mode.nix")
    (src + "/modules/nixos/specializations/secure-travel.nix")

    # Minimal user infrastructure
    (src + "/users/krit/nixos/shared/home/home-base.nix")
    (src + "/users/krit/nixos/shared/system/default-user.nix")
    (src + "/users/krit/nixos/shared/system/virtualisation.nix")
    (src + "/users/krit/nixos/shared/system/git-ssh-signing.nix")

    # Options the school specialisation sets (own user, secrets split, assets, wallpapers link, OneDrive mount, yazi go-to keys)
    (src + "/users/krit/common/toplevel/sops-secrets.nix")
    (src + "/users/krit/nixos/services/ext-dotfiles.nix")
    (src + "/modules/nixos/services/sddm/sddm-astronaut.nix")
    (src + "/modules/nixos/services/sddm/sddm-pixie.nix")
    (src + "/modules/nixos/services/sddm/sddm-qylock.nix")
    (src + "/modules/nixos/services/sddm/sddm-exclusive.nix")
    (src + "/modules/nixos/services/rclone-mount.nix")
    (src + "/users/krit/common/programs/file-managers/yazi/yazi-keymap.nix")

    # krit specializations
    (src + "/users/krit/nixos/specializations/guest.nix")
    (src + "/users/krit/nixos/specializations/secure-travel.nix")
    (src + "/users/krit/nixos/specializations/entertainment.nix")
    (src + "/users/krit/nixos/specializations/home.nix")
    (src + "/users/krit/nixos/specializations/school.nix")
  ];

  host = (denix.lib.configurations {
    moduleSystem = "nixos";
    homeManagerUser = "krit";
    extensions = with denix.lib.extensions; [
      args
      (base.withConfig {
        args.enable = true;
        rices.enable = false;
      })
    ];
    specialArgs = {
      inherit (flake) inputs;
      moduleSystem = "nixos";
    };
    paths = [
      (src + "/templates/tests/nixos/test-spec-contract/shared/host-spec-contract.nix")
    ] ++ nixosPaths;
    exclude = [ ];
  }).spec-contract;
  inherit (host) config;
  swayncOffBase = (host.extendModules { modules = [{ myconfig.services.swaync.enable = lib.mkOverride 60 false; }]; }).config;

  ryokuOffPaths =
    map (n: [ "programs" n ]) [ "cosmic" "driftwm" "gnome" "hyprland" "kde" "mango" "niri" "caelestia" "noctalia" "skwdWall" "vicinae" "walker" "swayosd" "waybar-driftwm" "waybar-hyprland" "waybar-mango" "waybar-niri" "fastfetch" "starship" ]
    ++ map (n: [ "services" n ]) [ "auto-cpufreq" "coffee" "hypridle" "sddm-astronaut" "sddm-pixie" "sddm-qylock" "swaync" "tlp" ]
    ++ [ [ "qt" ] [ "bluetooth" ] ];
  ryokuAllOn = host.extendModules {
    modules = [{
      config = lib.mkMerge (map (p: lib.setAttrByPath ([ "myconfig" ] ++ p ++ [ "enable" ]) (lib.mkOverride 60 true)) ryokuOffPaths);
    }];
  };
  ryokuBase = ryokuAllOn.config;
  ryokuSpec = ryokuBase.specialisation.ryoku.configuration;
  optOf = cfg: p: lib.attrByPath ([ "myconfig" ] ++ p ++ [ "enable" ]) null cfg;
  showPath = lib.concatStringsSep ".";
  ryokuOffCheck = paths:
    let
      baseNotOn = lib.filter (p: optOf ryokuBase p != true) paths;
      stillOn = lib.filter (p: optOf ryokuSpec p != false) paths;
    in
    if baseNotOn != [ ] then "FAIL: control: base twin does not have these on, the force-off is vacuous: ${toString (map showPath baseNotOn)}"
    else if stillOn != [ ] then "FAIL: still not false in the ryoku spec: ${toString (map showPath stillOn)}"
    else "ok";
  ryokuStayPaths = {
    "myconfig.services.audio" = [ "myconfig" "services" "audio" "enable" ];
    "services.pipewire" = [ "services" "pipewire" "enable" ];
    "services.gnome.gnome-keyring" = [ "services" "gnome" "gnome-keyring" "enable" ];
    "security.polkit" = [ "security" "polkit" "enable" ];
    "networking.networkmanager" = [ "networking" "networkmanager" "enable" ];
    "services.displayManager.sddm" = [ "services" "displayManager" "sddm" "enable" ];
    "services.power-profiles-daemon" = [ "services" "power-profiles-daemon" "enable" ];
    "programs.gpu-screen-recorder" = [ "programs" "gpu-screen-recorder" "enable" ];
  };
  ryokuProbeTwin = (host.extendModules {
    modules = [{
      specialisation.ryoku.configuration = lib.mkMerge (lib.mapAttrsToList (_: p: lib.setAttrByPath p (lib.mkOverride 10 false)) ryokuStayPaths);
    }];
  }).config.specialisation.ryoku.configuration;
  sddmTwin = host.extendModules {
    modules = [{
      myconfig.services.sddm-astronaut.enable = lib.mkOverride 60 true;
      myconfig.services.sddm-pixie.enable = lib.mkOverride 60 false;
    }];
  };

  # spec name → full NixOS config with that specialization applied
  spec = name: config.specialisation.${name}.configuration;
  # specHm name → home-manager config of the specialization's own constants.user
  specHm = name: (spec name).home-manager.users.${(spec name).myconfig.constants.user};

  checkOverride = name: baseVal: specVal: expected:
    if baseVal == expected then "FAIL: ${name}: base host already ${lib.boolToString expected}, override is vacuous"
    else checkBool name specVal expected;

  checkBool = name: actual: expected:
    if actual == expected then "ok"
    else "FAIL: ${name}: expected ${if expected then "true" else "false"}, got ${if actual then "true" else "false"}";

  checkStr = name: actual: expected:
    if actual == expected then "ok"
    else "FAIL: ${name}: expected '${expected}', got '${actual}'";

  checkContains = name: str: substr:
    if lib.strings.hasInfix substr str then "ok"
    else "FAIL: ${name}: expected to contain '${substr}'";

  guestAutostartRule = c: lib.findFirst (r: lib.hasInfix "/.config/xfce4/labwc/autostart" r) "" c.systemd.tmpfiles.rules;
  readDrv = d: builtins.readFile (builtins.appendContext d { ${d} = { path = true; }; });
  guestAutostartText = c: lib.concatMapStrings readDrv (builtins.attrNames (builtins.getContext (guestAutostartRule c)));
  hasPkg = pkglist: pname: builtins.any (p: (p.pname or p.name or "") == pname) pkglist;
  checkPkgInList = name: basePkgs: pkglist: pname:
    if hasPkg basePkgs pname then "FAIL: ${name}: '${pname}' already in base home.packages, check is vacuous"
    else if hasPkg pkglist pname then "ok"
    else "FAIL: ${name}: package '${pname}' not found in home.packages";

  baseHm = config.home-manager.users.krit;
  dndIn = wm: get:
    let
      has = c: builtins.any (lib.hasInfix "swaync-client -dn") (get c);
    in
    if has config then "FAIL: base ${wm} execOnce already enables DND, check is vacuous"
    else if has (spec "deep-focus") then "ok"
    else "FAIL: deep-focus ${wm} execOnce lacks 'swaync-client -dn': ${builtins.toJSON (get (spec "deep-focus"))}";
  off = sp: path: name: expected: checkOverride "${sp}.${name}" (path config) (path (spec sp)) expected;
in
{
  # ── guest ────────────────────────────────────────────────────────────────────
  check-guest-hyprland-disabled =
    off "guest" (c: c.myconfig.programs.hyprland.enable) "hyprland.enable" false;
  check-guest-stylix-disabled =
    off "guest" (c: c.myconfig.stylix.enable) "stylix.enable" false;
  check-guest-bluetooth-disabled =
    off "guest" (c: c.myconfig.bluetooth.enable) "bluetooth.enable" false;
  check-guest-hypridle-disabled =
    off "guest" (c: c.myconfig.services.hypridle.enable) "hypridle.enable" false;
  check-guest-coffee-disabled =
    off "guest" (c: c.myconfig.services.coffee.enable) "coffee.enable" false;
  check-guest-swaync-disabled =
    off "guest" (c: c.myconfig.services.swaync.enable) "swaync.enable" false;
  check-guest-claude-code-disabled =
    off "guest" (c: c.myconfig.programs.claude-code.enable) "claude-code.enable" false;
  check-guest-claude-desktop-disabled =
    off "guest" (c: c.myconfig.programs.claude-desktop.enable) "claude-desktop.enable" false;
  check-guest-codex-disabled =
    off "guest" (c: c.myconfig.programs.codex.enable) "codex.enable" false;
  check-guest-herdr-disabled =
    off "guest" (c: c.myconfig.programs.herdr.enable) "herdr.enable" false;
  check-guest-headroom-disabled =
    off "guest" (c: c.myconfig.programs.headroom.enable) "headroom.enable" false;
  check-guest-headroom-unit-absent =
    off "guest" (c: c.home-manager.users.krit.systemd.user.services ? headroom-proxy) "headroom-proxy unit present" false;
  check-guest-claude-wrappers-disabled =
    off "guest" (c: c.myconfig.krit.programs.claude-code-wrappers.enable) "claude-code-wrappers.enable" false;
  check-guest-tailscale-disabled =
    off "guest" (c: c.myconfig.services.tailscale.enable) "tailscale.enable" false;
  check-guest-tailscale-service-off =
    off "guest" (c: c.services.tailscale.enable) "services.tailscale.enable" false;
  check-guest-localsend-disabled =
    off "guest" (c: c.myconfig.services.localsend.enable) "localsend.enable" false;
  check-guest-openssh-disabled =
    off "guest" (c: c.services.openssh.enable) "openssh.enable" false;
  check-guest-avahi-disabled =
    off "guest" (c: c.services.avahi.enable) "avahi.enable" false;
  check-guest-docker-disabled =
    off "guest" (c: c.virtualisation.docker.enable) "docker.enable" false;
  check-guest-podman-disabled =
    off "guest" (c: c.virtualisation.podman.enable) "podman.enable" false;
  check-guest-allowed-users =
    if config.nix.settings.allowed-users == [ "krit" ] then "FAIL: base allowed-users already [ krit ], check is vacuous"
    else if (spec "guest").nix.settings.allowed-users == [ "krit" ] then "ok"
    else "FAIL: guest allowed-users is ${builtins.toJSON (spec "guest").nix.settings.allowed-users}, expected [ krit ] (the guest must not be a nix user)";
  check-guest-pat-token-mode =
    let mode = c: c.sops.secrets.github_fg_pat_token_nix.mode; in
    if mode config == "0400" then "FAIL: base PAT mode already 0400, check is vacuous"
    else checkStr "guest PAT secret mode" (mode (spec "guest")) "0400";
  check-guest-no-linger-persistence =
    let
      dirs = c: map (d: d.directory) c.environment.persistence."/persist".directories;
    in
    if !(builtins.elem "/var/lib/systemd/linger" (dirs config)) then "FAIL: base does not persist linger dir, check is vacuous"
    else if builtins.elem "/var/lib/systemd/linger" (dirs (spec "guest")) then "FAIL: guest still persists /var/lib/systemd/linger"
    else if !(builtins.elem "/etc/ssh" (dirs (spec "guest"))) then "FAIL: guest lost the other persisted directories"
    else "ok";
  check-guest-extra-groups =
    let g = (spec "guest").users.users.guest.extraGroups; in
    if lib.sort lib.lessThan g == [ "audio" "video" ] then "ok"
    else "FAIL: guest extraGroups is ${builtins.toJSON g}, expected audio and video only";
  check-guest-no-zenity-system-package =
    let
      has = c: hasPkg c.environment.systemPackages "zenity";
    in
    if has (spec "guest") then "FAIL: zenity in guest environment.systemPackages"
    else if !(lib.hasInfix "/bin/guest-welcome" (guestAutostartText (spec "guest"))) then "FAIL: control: guest labwc autostart does not run guest-welcome, so the zenity-free systemPackages proves nothing"
    else "ok";
  check-guest-welcome-desktop =
    let
      path = "xdg/autostart/guest-welcome.desktop";
      text = guestAutostartText (spec "guest");
    in
    if guestAutostartRule config != "" then "FAIL: base host already links a labwc autostart, check is vacuous"
    else if (spec "guest").environment.etc ? ${path} then "FAIL: guest still has the old ${path} entry"
    else if !(lib.hasPrefix "L+ " (guestAutostartRule (spec "guest"))) then "FAIL: guest labwc autostart is not an L+ link"
    else if !(lib.hasInfix "/bin/guest-welcome" text) then "FAIL: guest labwc autostart does not run /bin/guest-welcome"
    else checkContains "guest labwc autostart starts the session target" text "start --no-block guest-session.target";

  # ── deep-focus ───────────────────────────────────────────────────────────────
  check-deepfocus-swaync-enabled =
    if swayncOffBase.myconfig.services.swaync.enable then "FAIL: control: twin base still has swaync on"
    else checkBool "deep-focus.swaync.enable" swayncOffBase.specialisation.deep-focus.configuration.myconfig.services.swaync.enable true;
  check-deepfocus-hyprland-dnd =
    dndIn "hyprland" (c: c.myconfig.programs.hyprland.execOnce);
  check-deepfocus-niri-dnd =
    dndIn "niri" (c: c.myconfig.programs.niri.execOnce);
  check-deepfocus-mango-dnd =
    dndIn "mango" (c: c.myconfig.programs.mango.execOnce);
  check-deepfocus-mango-no-distractions =
    let
      lst = c: map lib.toLower c.myconfig.programs.mango.execOnce;
      bad = c: builtins.filter (e: lib.hasInfix "zapfast" e || lib.hasInfix "youtube" e) (lst c);
    in
    if bad config == [ ] then "FAIL: base mango execOnce has no zapfast/youtube, check is vacuous"
    else if bad (spec "deep-focus") != [ ] then "FAIL: deep-focus mango still starts: ${builtins.toJSON (bad (spec "deep-focus"))}"
    else if lst (spec "deep-focus") == [ ] then "FAIL: deep-focus mango execOnce is empty"
    else "ok";

  # ── driftwm ──────────────────────────────────────────────────────────────────
  check-guest-driftwm-disabled =
    off "guest" (c: c.myconfig.programs.driftwm.enable) "driftwm.enable" false;
  check-safemode-driftwm-disabled =
    off "safemode" (c: c.myconfig.programs.driftwm.enable) "driftwm.enable" false;
  check-securetravel-driftwm-disabled =
    off "secure-travel" (c: c.myconfig.programs.driftwm.enable) "driftwm.enable" false;
  check-entertainment-driftwm-disabled =
    off "entertainment" (c: c.myconfig.programs.driftwm.enable) "driftwm.enable" false;
  check-home-driftwm-enabled =
    if !config.myconfig.programs.driftwm.enable then "FAIL: control: base driftwm is off, nothing to keep on"
    else checkBool "home.driftwm.enable" (spec "home").myconfig.programs.driftwm.enable true;
  check-school-driftwm-disabled =
    off "school" (c: c.myconfig.programs.driftwm.enable) "driftwm.enable" false;
  check-deepfocus-driftwm-staged =
    let
      cmds = c: map (a: a.command) c.myconfig.programs.driftwm.startupApps;
      distracting = c: builtins.filter (e: lib.hasInfix "zapfast" e || lib.hasInfix "youtube" e) (cmds c);
      focus = spec "deep-focus";
    in
    if distracting config == [ ] || config.myconfig.programs.driftwm.startupCameras == [ ] then "FAIL: base driftwm has no distracting app or camera, check is vacuous"
    else if distracting focus != [ ] then "FAIL: deep-focus driftwm still starts: ${builtins.toJSON (distracting focus)}"
    else if !(builtins.any (lib.hasInfix "swaync-client -dn") (cmds focus)) then "FAIL: deep-focus driftwm does not enable DND: ${builtins.toJSON (cmds focus)}"
    else if focus.myconfig.programs.driftwm.startupCameras != [ ] then "FAIL: deep-focus driftwm keeps the base camera positions"
    else "ok";

  # ── safe-mode ────────────────────────────────────────────────────────────────
  check-safemode-stylix-disabled =
    off "safemode" (c: c.myconfig.stylix.enable) "stylix.enable" false;
  check-safemode-shell-bash =
    if config.myconfig.constants.shell == "bash" then "FAIL: base shell already bash, check is vacuous"
    else checkStr "safemode.constants.shell" (spec "safemode").myconfig.constants.shell "bash";
  check-safemode-terminal-xterm =
    if config.myconfig.constants.terminal.name == "xterm" then "FAIL: base terminal already xterm, check is vacuous"
    else checkStr "safemode.constants.terminal.name" (spec "safemode").myconfig.constants.terminal.name "xterm";
  check-safemode-hyprland-disabled =
    off "safemode" (c: c.myconfig.programs.hyprland.enable) "hyprland.enable" false;
  check-safemode-fastfetch-disabled =
    off "safemode" (c: c.myconfig.programs.fastfetch.enable) "fastfetch.enable" false;
  check-safemode-xserver-enabled =
    if config.services.xserver.enable then "FAIL: base xserver already enabled, check is vacuous"
    else checkBool "safemode.xserver.enable" (spec "safemode").services.xserver.enable true;
  check-safemode-tag =
    if builtins.elem "safemode-tty" config.system.nixos.tags then "FAIL: base already tagged safemode-tty, check is vacuous"
    else checkBool "safemode tag" (builtins.elem "safemode-tty" (spec "safemode").system.nixos.tags) true;
  check-safemode-icewm-enabled =
    off "safemode" (c: c.services.xserver.windowManager.icewm.enable) "icewm.enable" true;
  check-safemode-startx-enabled =
    off "safemode" (c: c.services.xserver.displayManager.startx.enable) "startx.enable" true;
  check-safemode-xinitrc-has-icewm =
    checkContains "safemode .xinitrc"
      (specHm "safemode").home.file.".xinitrc".text
      "icewm-session";
  check-safemode-alias-start-icewm =
    if baseHm.home.shellAliases ? "start-icewm" then "FAIL: base host already has start-icewm alias, check is vacuous"
    else
      checkStr "safemode.shellAliases.start-icewm"
        ((specHm "safemode").home.shellAliases."start-icewm" or "MISSING")
        "startx";

  # ── secure-travel ─────────────────────────────────────────────────────────────
  check-securetravel-bluetooth-radio-off-at-boot =
    off "secure-travel" (c: c.hardware.bluetooth.powerOnBoot) "bluetooth.powerOnBoot" false;
  check-securetravel-bluetooth-available =
    let st = spec "secure-travel"; in
    if (spec "guest").hardware.bluetooth.enable then "FAIL: control: guest has bluetooth on, override mechanism not proven"
    else if !(st.hardware.bluetooth.enable && st.services.blueman.enable) then "FAIL: secure-travel bluetooth/blueman not enabled (headphones must work)"
    else "ok";
  check-securetravel-hyprland-disabled =
    off "secure-travel" (c: c.myconfig.programs.hyprland.enable) "hyprland.enable" false;
  check-securetravel-tailscale-enabled =
    let st = spec "secure-travel"; in
    if (spec "guest").myconfig.services.tailscale.enable then "FAIL: control: guest has tailscale on, override mechanism not proven"
    else if !(st.myconfig.services.tailscale.enable && st.services.tailscale.enable) then "FAIL: secure-travel tailscale is off (it is the VPN)"
    else "ok";
  check-securetravel-tailscale-no-open-firewall =
    off "secure-travel" (c: c.services.tailscale.openFirewall) "tailscale.openFirewall" false;
  check-securetravel-no-trusted-interfaces =
    if config.networking.firewall.trustedInterfaces == [ "lo" ] then "FAIL: base trustedInterfaces already [ lo ], check is vacuous"
    else checkBool "secure-travel trustedInterfaces == [ lo ]" ((spec "secure-travel").networking.firewall.trustedInterfaces == [ "lo" ]) true;
  check-securetravel-localsend-disabled =
    off "secure-travel" (c: c.myconfig.services.localsend.enable) "localsend.enable" false;
  check-securetravel-coffee-disabled =
    off "secure-travel" (c: c.myconfig.services.coffee.enable) "coffee.enable" false;
  check-securetravel-nix-ld-disabled =
    off "secure-travel" (c: c.myconfig.programs.nix-ld.enable) "nix-ld.enable" false;
  check-securetravel-claude-code-disabled =
    off "secure-travel" (c: c.myconfig.programs.claude-code.enable) "claude-code.enable" false;
  check-securetravel-claude-desktop-disabled =
    off "secure-travel" (c: c.myconfig.programs.claude-desktop.enable) "claude-desktop.enable" false;
  check-securetravel-codex-disabled =
    off "secure-travel" (c: c.myconfig.programs.codex.enable) "codex.enable" false;
  check-securetravel-herdr-disabled =
    off "secure-travel" (c: c.myconfig.programs.herdr.enable) "herdr.enable" false;
  check-securetravel-headroom-disabled =
    off "secure-travel" (c: c.myconfig.programs.headroom.enable) "headroom.enable" false;
  check-securetravel-headroom-unit-absent =
    off "secure-travel" (c: c.home-manager.users.krit.systemd.user.services ? headroom-proxy) "headroom-proxy unit present" false;
  check-securetravel-claude-wrappers-disabled =
    off "secure-travel" (c: c.myconfig.krit.programs.claude-code-wrappers.enable) "claude-code-wrappers.enable" false;
  check-securetravel-zen-disabled =
    off "secure-travel" (c: c.myconfig.programs.zen.browser.enable) "zen.browser.enable" false;
  check-securetravel-browser-constant =
    if config.myconfig.constants.browser == "librewolf" then "FAIL: base browser already librewolf, check is vacuous"
    else checkStr "secure-travel.constants.browser" (spec "secure-travel").myconfig.constants.browser "librewolf";
  check-securetravel-gnome-enabled =
    off "secure-travel" (c: c.myconfig.programs.gnome.enable) "gnome.enable" true;
  check-securetravel-exitnode-warn-unit =
    let
      u = c: c.home-manager.users.krit.systemd.user;
      st = u (spec "secure-travel");
    in
    if (u config).services ? secure-travel-exitnode-warn then "FAIL: base already has the exit node warn unit, check is vacuous"
    else if !(st.services ? secure-travel-exitnode-warn && st.timers ? secure-travel-exitnode-warn) then "FAIL: user service/timer secure-travel-exitnode-warn missing"
    else if st.timers.secure-travel-exitnode-warn.Timer.OnActiveSec != "45s" || st.timers.secure-travel-exitnode-warn.Timer.OnUnitActiveSec != "2min" then "FAIL: timer cadence is not 45s/2min"
    else "ok";
  check-securetravel-trayscale-installed =
    let
      names = c: map (p: p.pname or p.name or "") c.home-manager.users.krit.home.packages;
    in
    if !(builtins.elem "trayscale" (names (spec "secure-travel"))) then "FAIL: trayscale missing from secure-travel krit home.packages"
    else "ok";
  check-securetravel-no-dispatcher-killswitch =
    let st = spec "secure-travel"; in
    if st.networking.networkmanager.wifi.macAddress != "random" then "FAIL: control: secure-travel NetworkManager settings not evaluated"
    else if st.networking.networkmanager.dispatcherScripts == [ ] then "ok"
    else "FAIL: secure-travel still installs a root NM dispatcher script";

  # ── entertainment ─────────────────────────────────────────────────────────────
  check-entertainment-kde-enabled =
    off "entertainment" (c: c.myconfig.programs.kde.enable) "kde.enable" true;
  check-entertainment-hyprland-disabled =
    off "entertainment" (c: c.myconfig.programs.hyprland.enable) "hyprland.enable" false;

  # ── school ────────────────────────────────────────────────────────────────────
  check-school-browser-constant =
    if config.myconfig.constants.browser == "zen-beta" then "FAIL: base browser already zen-beta, check is vacuous"
    else checkStr "school.constants.browser" (spec "school").myconfig.constants.browser "zen-beta";
  check-school-user-constant =
    if config.myconfig.constants.user == "krit-school" then "FAIL: base user already krit-school, check is vacuous"
    else checkStr "school.constants.user" (spec "school").myconfig.constants.user "krit-school";
  check-school-editor-constant =
    if config.myconfig.constants.editor == "nvim" then "FAIL: base editor already nvim, check is vacuous"
    else checkStr "school.constants.editor" (spec "school").myconfig.constants.editor "nvim";
  check-school-setup-script =
    checkPkgInList "school home.packages" baseHm.home.packages (specHm "school").home.packages "school-distrobox-setup";
  check-school-check-script =
    checkPkgInList "school home.packages" baseHm.home.packages (specHm "school").home.packages "school-distrobox-check";
  check-school-clear-script =
    checkPkgInList "school home.packages" baseHm.home.packages (specHm "school").home.packages "school-distrobox-clear";

  # ── home ──────────────────────────────────────────────────────────────────────
  check-home-monitors =
    let
      ms = (spec "home").myconfig.programs.hyprland.monitors;
      bad = builtins.filter (m: (m.output or "") == "" || ((m.mode or "") == "" && !(m.disabled or false))) ms;
    in
    if ms == config.myconfig.programs.hyprland.monitors then "FAIL: home spec monitors equal base host monitors, spec forces nothing"
    else if builtins.all (m: m.disabled or false) ms then "FAIL: home spec sets no enabled monitor"
    else if bad != [ ] then "FAIL: home spec has ${toString (builtins.length bad)} monitor(s) without output/mode"
    else "ok";

  # ── ryoku ─────────────────────────────────────────────────────────────────────
  check-ryoku-forced-off-programs =
    ryokuOffCheck (lib.filter (p: builtins.head p == "programs") ryokuOffPaths);
  check-ryoku-forced-off-services =
    ryokuOffCheck (lib.filter (p: builtins.head p == "services") ryokuOffPaths);
  check-ryoku-forced-off-system =
    ryokuOffCheck (lib.filter (p: builtins.length p == 1) ryokuOffPaths);
  check-ryoku-theme-catppuccin-off =
    if !ryokuBase.myconfig.constants.theme.catppuccin then "FAIL: control: base twin has catppuccin off, the force-off is vacuous"
    else checkBool "ryoku.constants.theme.catppuccin" ryokuSpec.myconfig.constants.theme.catppuccin false;
  check-ryoku-base-has-no-ryoku =
    if !(lib.hasAttrByPath [ "programs" "ryoku" "enable" ] config) then "FAIL: control: programs.ryoku is not declared (Ryoku module not imported)"
    else if config.programs.ryoku.enable then "FAIL: the base host itself enables programs.ryoku"
    else if !(spec "ryoku").programs.ryoku.enable then "FAIL: the ryoku spec does not enable programs.ryoku"
    else "ok";
  check-ryoku-user-constant =
    let u = (spec "ryoku").myconfig.constants.user; in
    if u == config.myconfig.constants.user then "FAIL: ryoku spec runs as the base user '${u}'"
    else checkStr "ryoku.constants.user" u "${config.myconfig.constants.user}-ryoku";
  check-ryoku-default-compositor =
    if config.programs.ryoku.defaultCompositor != null then "FAIL: control: base already has a Ryoku default compositor"
    else checkStr "ryoku defaultCompositor" (spec "ryoku").programs.ryoku.defaultCompositor "hyprland";
  check-ryoku-services-stay-on =
    let
      off = lib.filterAttrs (_: p: lib.attrByPath p null ryokuSpec != true) ryokuStayPaths;
      blind = lib.filterAttrs (_: p: lib.attrByPath p null ryokuProbeTwin != false) ryokuStayPaths;
    in
    if blind != { } then "FAIL: control: the probe cannot see these going off: ${toString (lib.attrNames blind)}"
    else if off != { } then "FAIL: not enabled in the ryoku spec: ${toString (lib.attrNames off)}"
    else "ok";
  check-ryoku-sddm-ryoku-theme =
    let theme = c: c.services.displayManager.sddm.theme; in
    if theme sddmTwin.config == "ryoku" then "FAIL: control: the base twin (sddm-astronaut on) already themes sddm 'ryoku'"
    else checkStr "ryoku sddm theme" (theme sddmTwin.config.specialisation.ryoku.configuration) "ryoku";
  check-ryoku-power-profiles-daemon-on =
    if ryokuBase.services.power-profiles-daemon.enable then "FAIL: control: the base twin (auto-cpufreq and tlp on) still has power-profiles-daemon, the shell cannot prove anything"
    else checkBool "ryoku services.power-profiles-daemon" ryokuSpec.services.power-profiles-daemon.enable true;
  check-ryoku-sessions-present =
    let
      names = c: lib.concatMap (p: p.providedSessions or [ ]) c.services.displayManager.sessionPackages;
      want = [ "ryoku-hyprland" "ryoku-niri" ];
      offered = (spec "ryoku").services.displayManager.sessionData.sessionNames;
      missing = lib.filter (n: !(lib.elem n offered)) want;
    in
    if lib.any (n: lib.elem n (names config)) (want ++ [ "ryoku-umbriel" ]) then "FAIL: control: the base host already provides a ryoku session"
    else if !(lib.elem "ryoku-umbriel" (names (spec "ryoku"))) then "FAIL: control: Ryoku no longer adds ryoku-umbriel to sessionPackages, the filter is untested"
    else if missing != [ ] then "FAIL: ryoku spec lacks sessions: ${toString missing}"
    else if lib.elem "ryoku-umbriel" offered then "FAIL: ryoku-umbriel is still offered by the session data: ${toString offered}"
    else if (spec "ryoku").services.displayManager.sessionData.autologinSession == "ryoku-umbriel" then "FAIL: autologin into ryoku-umbriel"
    else "ok";
}
