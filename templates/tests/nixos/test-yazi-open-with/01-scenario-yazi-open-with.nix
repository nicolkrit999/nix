let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  lib = flake.inputs.nixpkgs.lib;
  fxDarwin = import ../../lib/fixture-host-darwin.nix flake;

  mk = lib.mkForce;
  enable = { myconfig.krit.programs.yazi.enable = mk true; };
  show = builtins.toJSON;
  check = cond: detail: if cond then "ok" else "FAIL: ${detail}";

  linuxSys = flake.nixosConfigurations.template-host-minimal.extendModules { modules = [ enable ]; };
  darwinSys = fxDarwin.mkDarwin {
    paths = map (p: fxDarwin.src + p) [
      "/modules/common/programs/yazi.nix"
      "/modules/darwin/toplevel/stylix-darwin.nix"
      "/users/krit/common/toplevel/nas-identity.nix"
      "/users/krit/common/programs/file-managers/yazi/yazi.nix"
      "/users/krit/common/programs/file-managers/yazi/yazi-keymap.nix"
      "/users/krit/common/programs/file-managers/yazi/yazi-theme.nix"
      "/users/krit/common/programs/file-managers/yazi/init-lua.nix"
    ];
    modules = [ enable ];
  };
  standaloneHome = flake.homeConfigurations."krit@template-host-minimal".extendModules { modules = [ enable ]; };

  extraGo = { on = [ "g" "o" ]; run = "cd ~/opencloud"; desc = "Go ~/opencloud"; };
  goTwinSys = linuxSys.extendModules {
    modules = [{ myconfig.krit.programs.yazi = { goToExclude = [ "n" "P" "m" ]; goToExtra = [ extraGo ]; }; }];
  };

  hmOf = sys: sys.config.home-manager.users.${sys.config.myconfig.constants.user};
  linux = (hmOf linuxSys).programs.yazi;
  darwin = (fxDarwin.hmOf darwinSys.config).programs.yazi;
  nas = standaloneHome.config.programs.yazi;
  goTwin = (hmOf goTwinSys).programs.yazi;

  expectedBefore = [
    [ "open" "reveal" ]
    [ "edit" "reveal" ]
    [ "open" "reveal" ]
    [ "play" "reveal" ]
    [ "extract" "reveal" ]
    [ "edit" "reveal" ]
    [ "edit" "reveal" ]
    [ "edit" "reveal" ]
    "download"
    [ "edit" "reveal" ]
    [ "open" "trash" ]
    [ "open" "reveal" ]
  ];
  expectedLinux = [
    [ "open" "open-with" "copy" "paste" "print" "virustotal" "reveal" ]
    [ "edit" "open-with" "copy" "paste" "print" "virustotal" "reveal" ]
    [ "open" "open-with" "copy" "paste" "print" "virustotal" "reveal" ]
    [ "play" "open-with" "copy" "paste" "print" "virustotal" "reveal" ]
    [ "extract" "open-with" "copy" "paste" "print" "virustotal" "reveal" ]
    [ "edit" "open-with" "copy" "paste" "print" "virustotal" "reveal" ]
    [ "edit" "open-with" "copy" "paste" "print" "virustotal" "reveal" ]
    [ "edit" "open-with" "copy" "paste" "print" "virustotal" "reveal" ]
    "download"
    [ "edit" "open-with" "copy" "paste" "print" "virustotal" "reveal" ]
    [ "open" "open-with" "copy" "paste" "print" "virustotal" "trash" ]
    [ "open" "open-with" "copy" "paste" "print" "virustotal" "reveal" ]
  ];
  insertVt = u: if builtins.isList u then [ (lib.head u) "virustotal" ] ++ lib.tail u else u;
  expectedDarwin = map insertVt expectedBefore;
  expectedFirst = [ "open" "edit" "open" "play" "extract" "edit" "edit" "edit" "download" "edit" "open" "open" ];
  existingOpeners = [ "download" "edit" "extract" "open" "play" "reveal" "trash" ];
  sansVt = lib.filterAttrs (n: _: n != "virustotal");

  firstOf = u: if builtins.isList u then lib.head u else u;
  rulesOf = y: y.settings.open.rules;
  uses = y: map (r: r.use) (rulesOf y);

  useProblems = withEntry: rules:
    let
      want = if withEntry then expectedLinux else expectedDarwin;
      got = map (r: r.use) rules;
    in
    lib.optional (lib.length got != lib.length want) "rule count ${toString (lib.length got)} != ${toString (lib.length want)}"
    ++ lib.concatLists (lib.zipListsWith (g: w: lib.optional (g != w) "${show g} != ${show w}") got want);

  setUse = i: f: rules: lib.imap0 (j: r: if j == i then r // { use = f r.use; } else r) rules;

  openersOf = y: y.settings.opener;
  openerNames = y: lib.sort lib.lessThan (lib.attrNames (openersOf y));
  unresolved = y: lib.unique (lib.filter (n: !(openersOf y ? ${n})) (lib.concatMap (u: if builtins.isList u then u else [ u ]) (uses y)));

  runOf = y: (lib.head (openersOf y).open-with).run;
  ctxNames = v: lib.attrNames (builtins.getContext (builtins.toJSON v));
  linuxRefs = y: lib.filter (n: lib.any (s: lib.hasInfix s n) [ "yazi-open-with" "gtk" "glib" ]) (ctxNames y.settings);
  helperDrvs = lib.filter (n: lib.hasSuffix "-yazi-open-with.drv" n) (ctxNames (openersOf linux));

  keysOf = e: let on = e.on or [ ]; in if builtins.isList on then on else [ on ];
  mgrBindings = km: (km.mgr.prepend_keymap or [ ]) ++ (km.mgr.append_keymap or [ ]) ++ (km.mgr.keymap or [ ]);
  bindsO = km: lib.filter (e: keysOf e != [ ] && builtins.elem (lib.head (keysOf e)) [ "O" "<S-o>" ]) (mgrBindings km);

  isGo = e: let k = keysOf e; in lib.length k == 2 && lib.head k == "g";
  goChords = km: map (e: [ (lib.elemAt (keysOf e) 1) e.run ]) (lib.filter isGo (mgrBindings km));
  nonGo = km: lib.filter (e: !(isGo e)) (mgrBindings km);
  flakeDirOf = sys: sys.config.myconfig.constants.flakeDir;
  goDefaults = { flakeDir, trash, mounts }: [
    [ "c" "cd ~/.config" ]
    [ "d" "cd ~/Downloads" ]
    [ "D" "cd ~/Documents" ]
    [ "n" "cd ~/${flakeDir}" ]
    [ "p" "cd ~/Pictures" ]
    [ "P" "cd ~/${flakeDir}/templates/krit/dev-environments" ]
    [ "v" "cd ~/Videos" ]
    [ "." "cd ~/dotfiles" ]
    [ "t" trash ]
    [ "m" mounts ]
    [ "M" "cd ~/momentary" ]
  ];
  goLinux = sys: goDefaults { flakeDir = flakeDirOf sys; trash = "cd ~/.local/share/Trash/files"; mounts = "cd /mnt"; };
  goDarwin = sys: goDefaults { flakeDir = flakeDirOf sys; trash = "plugin trash"; mounts = "cd /Volumes"; };

  helperPrefix = "/nix/store/[a-z0-9]{32}-yazi-open-with/bin/yazi-open-with";
  runShape = run: builtins.match "${helperPrefix} %s1" (builtins.unsafeDiscardStringContext run) != null;
  openWithShapeDesc = d: y:
    let o = (openersOf y).open-with or [ ]; in
    lib.length o == 1
    && (lib.head o).desc == d
    && (lib.head o).block == true
    && (lib.head o).for == "linux"
    && runShape (runOf y);
  openWithShape = openWithShapeDesc "Open with";
  vtShape = y:
    let o = (openersOf y).virustotal or [ ]; in
    lib.length o == 1
    && (lib.head o).desc == "Scan with VirusTotal"
    && (lib.head o).for == "unix"
    && builtins.match "(env VT_APIKEY_FILE=('[^']+'|[^ ']+) )?/nix/store/[a-z0-9]{32}-yazi-virustotal/bin/yazi-virustotal %s1" (builtins.unsafeDiscardStringContext (lib.head o).run) != null;
  helperPathOf = run: lib.head (lib.splitString " " (builtins.unsafeDiscardStringContext run));

  checks = {
    check-linux-pick-title-menu = check (linux.settings.pick.open_title == "Menu")
      "pick.open_title is ${show (linux.settings.pick.open_title or null)}";
    check-linux-open-with-opener-shape = check (openWithShape linux)
      "opener.open-with is ${show (builtins.unsafeDiscardStringContext (show (openersOf linux).open-with or null))}";
    check-linux-open-with-run-is-single-helper-closure = check (lib.length helperDrvs == 1)
      "the opener settings reference ${toString (lib.length helperDrvs)} yazi-open-with derivations, expected 1";
    check-linux-existing-openers-kept = check (openerNames linux == lib.sort lib.lessThan (existingOpeners ++ [ "virustotal" "open-with" "copy" "paste" "print" ]))
      "opener names ${show (openerNames linux)}";
    check-linux-existing-openers-identical-to-darwin = check
      (sansVt (builtins.removeAttrs (openersOf linux) [ "open-with" "copy" "paste" "print" ]) == sansVt (openersOf darwin))
      "an existing opener differs between linux and darwin, so the open-with change touched it";
    check-linux-open-rules-have-open-with-second = check (useProblems true (rulesOf linux) == [ ])
      "open.rules use lists: ${show (useProblems true (rulesOf linux))}";
    check-linux-first-opener-unchanged = check (map (r: firstOf r.use) (rulesOf linux) == expectedFirst)
      "first openers ${show (map (r: firstOf r.use) (rulesOf linux))}";
    check-linux-catch-all-rule-last = check ((lib.last (rulesOf linux)).url or null == "*")
      "the last open rule is not the catch-all url \"*\"";
    check-linux-every-used-opener-resolves = check (unresolved linux == [ ])
      "open rules use undefined openers ${show (unresolved linux)}";
    check-linux-keymap-leaves-O-alone = check (mgrBindings linux.keymap != [ ] && bindsO linux.keymap == [ ])
      "mgr keymap binds O (${show (bindsO linux.keymap)}) or is empty (${toString (lib.length (mgrBindings linux.keymap))} entries)";

    check-linux-goto-chords-unchanged-by-default = check (goChords linux.keymap == goLinux linuxSys)
      "linux g-chords with no exclusions/extras: ${show (goChords linux.keymap)}";
    check-standalone-home-goto-chords-unchanged-by-default = check (goChords nas.keymap == goLinux standaloneHome)
      "standalone home g-chords with no exclusions/extras: ${show (goChords nas.keymap)}";
    check-darwin-goto-chords-unchanged-by-default = check (goChords darwin.keymap == goDarwin darwinSys)
      "darwin g-chords with no exclusions/extras: ${show (goChords darwin.keymap)}";
    check-goto-exclude-and-extra-apply = check
      (goChords goTwin.keymap == (lib.filter (c: !(builtins.elem (lib.head c) [ "n" "P" "m" ])) (goLinux linuxSys)) ++ [ [ "o" "cd ~/opencloud" ] ]
        && nonGo goTwin.keymap == nonGo linux.keymap)
      "twin g-chords ${show (goChords goTwin.keymap)}; non-g keymap equal to the default: ${show (nonGo goTwin.keymap == nonGo linux.keymap)}";
    check-control-goto-twin-differs-from-default = check
      (goChords goTwin.keymap != goChords linux.keymap && lib.length (goChords linux.keymap) == 11 && lib.length (goChords goTwin.keymap) == 9)
      "the exclusion/extra twin reads like the default, so the unchanged-by-default checks cannot discriminate";
    check-control-goto-extractor-flags-a-changed-run = check
      (goChords { mgr.prepend_keymap = [{ on = [ "g" "c" ]; run = "cd /elsewhere"; } { on = "x"; run = "y"; }]; } == [ [ "c" "cd /elsewhere" ] ]
        && goChords { mgr.prepend_keymap = [{ on = [ "g" "c" ]; run = "cd /elsewhere"; }]; } != [ (lib.head (goLinux linuxSys)) ])
      "the g-chord extractor mis-reads a planted chord or ignores a changed run string";

    check-standalone-home-has-open-with = check
      (openWithShape nas && useProblems true (rulesOf nas) == [ ] && nas.settings.pick.open_title == "Menu")
      "standalone home yazi: shape=${show (openWithShape nas)}, problems=${show (useProblems true (rulesOf nas))}, title=${show (nas.settings.pick.open_title or null)}";

    check-virustotal-opener-on-linux-and-darwin = check (vtShape linux && vtShape darwin && vtShape nas)
      "virustotal opener shape: linux=${show (vtShape linux)} darwin=${show (vtShape darwin)} standalone=${show (vtShape nas)}";
    check-control-virustotal-shape-rejects-other-run = check
      (!(vtShape { settings.opener.virustotal = [{ desc = "Scan with VirusTotal"; for = "unix"; run = "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-other/bin/other %s1"; }]; })
        && !(vtShape { settings.opener.virustotal = [{ desc = "Scan with VirusTotal"; for = "unix"; run = "env VT_APIKEY_FILE='/run/x' /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-other/bin/other %s1"; }]; })
        && !(vtShape { settings.opener = { }; }))
      "the virustotal shape check accepts a foreign run string (plain or env-prefixed) or a missing opener";

    check-darwin-pick-title-menu = check (darwin.settings.pick.open_title == "Menu")
      "darwin pick.open_title is ${show (darwin.settings.pick.open_title or null)}";
    check-darwin-no-open-with-opener = check (openerNames darwin == lib.sort lib.lessThan (existingOpeners ++ [ "virustotal" ]))
      "darwin opener names ${show (openerNames darwin)}";
    check-darwin-rules-unchanged = check (useProblems false (rulesOf darwin) == [ ])
      "darwin open.rules use lists: ${show (useProblems false (rulesOf darwin))}";
    check-darwin-settings-do-not-reference-linux-helper = check (linuxRefs darwin == [ ])
      "darwin yazi settings reference ${show (linuxRefs darwin)}";
    check-darwin-every-used-opener-resolves = check (unresolved darwin == [ ])
      "darwin open rules use undefined openers ${show (unresolved darwin)}";
    check-darwin-keymap-leaves-O-alone = check (mgrBindings darwin.keymap != [ ] && bindsO darwin.keymap == [ ])
      "darwin mgr keymap binds O (${show (bindsO darwin.keymap)})";

    check-control-linux-settings-do-reference-helper = check (lib.any (n: lib.hasInfix "yazi-open-with" n) (linuxRefs linux))
      "the linuxRefs probe finds nothing on linux, so the darwin no-reference check is vacuous";
    check-control-lint-flags-open-with-last = check
      (useProblems true (setUse 0 (_: [ "open" "reveal" "open-with" ]) (rulesOf linux)) != [ ])
      "the use-list lint accepts open-with appended last";
    check-control-lint-flags-open-with-first = check
      (useProblems true (setUse 0 (_: [ "open-with" "open" "reveal" ]) (rulesOf linux)) != [ ]
        && map firstOf (setUse 0 (_: [ "open-with" "open" "reveal" ]) (rulesOf linux)) != expectedFirst)
      "the lint and the first-opener literal accept open-with as the first opener";
    check-control-lint-flags-virustotal-before-open-with = check
      (useProblems true (setUse 0 (_: [ "open" "virustotal" "open-with" "copy" "paste" "reveal" ]) (rulesOf linux)) != [ ])
      "the use-list lint accepts virustotal before open-with";
    check-control-old-desc-rejected = check
      (openWithShape linux && !(openWithShapeDesc "Open with..." linux))
      "the desc check cannot tell Open with from the old Open with...";
    check-control-lint-flags-missing-open-with = check
      (useProblems true (setUse 11 (u: lib.remove "open-with" u) (rulesOf linux)) != [ ])
      "the use-list lint accepts a rule without open-with";
    check-control-lint-flags-changed-first-opener = check
      (useProblems true (setUse 1 (_: [ "reveal" "open-with" "edit" ]) (rulesOf linux)) != [ ]
        && map firstOf (setUse 1 (_: [ "reveal" "open-with" "edit" ]) (rulesOf linux)) != expectedFirst)
      "the lint and the first-opener literal accept a swapped first opener";
    check-control-lint-flags-download-rule-touched = check
      (useProblems true (setUse 8 (_: [ "download" "open-with" ]) (rulesOf linux)) != [ ])
      "the use-list lint accepts open-with on the vfs download rule";
    check-control-lint-flags-darwin-with-entry = check (useProblems false (rulesOf linux) != [ ])
      "the darwin lint accepts the linux rules, so it cannot detect a leaked entry";
    check-control-unresolved-opener-detected = check
      (unresolved (linux // { settings = linux.settings // { open.rules = setUse 0 (u: u ++ [ "nope" ]) (rulesOf linux); }; }) == [ "nope" ])
      "the unresolved-opener probe does not flag a planted unknown opener";
    check-control-run-shape-rejects-other-conventions = check
      (lib.all (s: !(runShape "${helperPathOf (runOf linux)} ${s}")) [ ''"$1"'' "$1" ''"$@"'' ''"%s1"'' "'%s1'" "%s" "%S" "%h" ]
        && runShape "${helperPathOf (runOf linux)} %s1")
      "the run-shape check accepts a positional / quoted / spread placeholder, or rejects the real %s1 form";
    check-control-keymap-lint-detects-O = check
      (bindsO { mgr.prepend_keymap = [{ on = [ "O" ]; run = "x"; }]; } != [ ]
        && bindsO { mgr.prepend_keymap = [{ on = [ "O" "x" ]; run = "x"; }]; } != [ ]
        && bindsO { mgr.prepend_keymap = [{ on = "<S-o>"; run = "x"; }]; } != [ ]
        && bindsO { mgr.prepend_keymap = [{ on = [ "o" ]; run = "x"; }]; } == [ ])
      "the keymap lint misses a planted O / O-chord / <S-o> binding or flags lowercase o";
  };
  guard = v: let r = builtins.tryEval (builtins.deepSeq v v); in if r.success then r.value else "FAIL: eval error (option missing or throw)";
in
{
  checks = lib.mapAttrs (_: guard) checks;
  helperDrv = lib.head helperDrvs;
  openWithRun = builtins.unsafeDiscardStringContext (runOf linux);
  yaziDrv = linux.package.drvPath;
}
