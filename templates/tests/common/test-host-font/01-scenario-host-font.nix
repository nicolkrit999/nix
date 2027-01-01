let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  src = /. + builtins.unsafeDiscardStringContext flake.outPath;
  lib = flake.inputs.nixpkgs.lib;
  denix = flake.inputs.denix;
  here = src + "/templates/tests/common/test-host-font";
  noCtx = builtins.unsafeDiscardStringContext;

  fontModules = [
    (src + "/modules/common/config/constants.nix")
    (src + "/modules/common/config/fonts.nix")
  ];
  hostsFor = moduleSystem: paths: denix.lib.configurations {
    inherit moduleSystem paths;
    homeManagerUser = "krit";
    extensions = with denix.lib.extensions; [
      args
      (base.withConfig {
        args.enable = true;
        rices.enable = false;
      })
    ];
    specialArgs = { inherit (flake) inputs; inherit moduleSystem; };
    exclude = [ ];
  };

  nixosBase = (hostsFor "nixos" (fontModules ++ [
    (here + "/host")
    (src + "/modules/nixos/toplevel/home-manager.nix")
    (src + "/modules/nixos/config/constants-nixos.nix")
  ])).host-font.extendModules {
    modules = [{
      nixpkgs.hostPlatform = "x86_64-linux";
      system.stateVersion = "25.11";
    }];
  };
  homeBase = (hostsFor "home" (fontModules ++ [
    (here + "/host")
    (src + "/modules/nixos/config/constants-nixos.nix")
  ]))."krit@host-font";

  dfx = import ../../lib/fixture-host-darwin.nix flake;
  darwinBase = dfx.mkDarwin {
    paths = [
      (src + "/modules/darwin/toplevel/stylix-darwin.nix")
    ];
  };

  eval = base: font: (base.extendModules { modules = [{ myconfig.constants.font = lib.mkOverride 10 font; }]; }).config;

  pick = lib.filter (lib.hasInfix "constants.font");
  view = c: hm: {
    font = c.myconfig.constants.resolvedFont;
    warnings = pick c.warnings;
    failed = pick (map (a: a.message) (lib.filter (a: !a.assertion) c.assertions));
    json = if hm.xdg.configFile ? "host-font/font.json" then builtins.fromJSON hm.xdg.configFile."host-font/font.json".text else null;
    homeFonts = lib.filter (lib.hasPrefix "nerd-fonts") (map (p: noCtx (p.name or "")) hm.home.packages);
  };
  nixos = font: let c = eval nixosBase font; in view c c.home-manager.users.krit;
  home = font: let c = eval homeBase font; in view c c;
  darwinC = font: eval darwinBase font;
  darwin = font: let c = darwinC font; in view c c.home-manager.users.krit;

  generated = lib.importJSON (src + "/modules/common/config/nerd-families.json");
  pkgs = flake.inputs.nixpkgs.legacyPackages.x86_64-linux;
  manifestDir = pkgs.path + "/pkgs/data/fonts/nerd-fonts/manifests";
  manifest = lib.importJSON (manifestDir + "/fonts.json");
  release = lib.importJSON (manifestDir + "/release.json");
  attrName = cask: let l = lib.toLower cask; in if builtins.match "^[[:digit:]].*" l != null then "_${l}" else l;

  familyOf = attr: n: lib.findFirst (f: f.name == n) (throw "no family ${n} in ${attr}") generated.fonts.${attr}.families;
  def = attr: let i = generated.fonts.${attr}; in builtins.elemAt i.families i.default;
  names = f: { inherit (f) name mono propo; };
  got = v: { inherit (v.font) name mono propo; };
  drvs = v: map (p: noCtx p.drvPath) v.font.packages;
  attrsOfV = v: map (p: noCtx p.name) v.font.packages;
  pkgName = a: noCtx pkgs.nerd-fonts.${a}.name;

  all = conds:
    let bad = lib.filter (c: !c.ok) conds;
    in if bad == [ ] then "ok" else "FAIL: ${lib.concatMapStringsSep "; " (c: c.msg) bad}";
  eq = msg: a: b: { ok = a == b; msg = "${msg}: got ${builtins.toJSON a}, want ${builtins.toJSON b}"; };
  has = msg: needle: list: { ok = builtins.any (lib.hasInfix needle) list; msg = "${msg}: nothing contains '${needle}' in ${builtins.toJSON list}"; };
  quiet = v: [ (eq "warnings" v.warnings [ ]) (eq "failed assertions" v.failed [ ]) ];

  unset = nixos null;
  explicit = nixos "jetbrains-mono";
  fira = nixos "fira-code";
  bad = nixos "dejavu_fonts";
  mixed = nixos { main = "fira-code"; mono = "hack"; };
  typo = nixos { main = "fira-code"; propo = "firacode"; mono = "not-a-font"; };
  noMono = nixos "ubuntu";
  multiBare = nixos "meslo-lg";
  multi = nixos { main = "meslo-lg"; family = "MesloLGS Nerd Font"; };
  badFamily = nixos { main = "jetbrains-mono"; family = "No Such Nerd Font"; };
  badFamilyNoDefault = nixos { main = "meslo-lg"; family = "No Such Nerd Font"; };

  # no mkOverride here: the fixture must reach the option's own default
  noDefinition = base: hmOf: systemDrvs:
    let
      sig = b:
        let
          c = b.config;
          hm = hmOf c;
          f = c.myconfig.constants.resolvedFont;
          drv = p: noCtx p.drvPath;
        in
        {
          inherit (f) explicit name mono propo advance propoAdvance casks;
          inherit (c) warnings;
          failed = map (a: a.message) (lib.filter (a: !a.assertion) c.assertions);
          file = noCtx f.file;
          packages = map drv f.packages;
          extraPackages = map drv f.extraPackages;
          mainPackages = map drv [ f.package f.propoPackage ];
          homePackages = map drv hm.home.packages;
          activation = drv hm.home.activationPackage;
          system = map drv (systemDrvs c);
          json = if hm.xdg.configFile ? "host-font/font.json" then hm.xdg.configFile."host-font/font.json".text else null;
        };
      set = font: base.extendModules { modules = [{ myconfig.constants.font = lib.mkOverride 10 font; }]; };
      prio = b: b.options.myconfig.constants.font.highestPrio;
      default = prio base;
      absent = sig base;
      null_ = sig (set null);
      differing = a: b: lib.filter (k: a.${k} != b.${k}) (builtins.attrNames a);
      fira = differing absent (sig (set "fira-code"));
    in
    all [
      (eq "fixture defines no font (option priority)" default (lib.mkOptionDefault null).priority)
      { ok = prio (set null) != default; msg = "control: explicit null has the same priority as no definition"; }
      (eq "differs from explicit null in" (differing absent null_) [ ])
      (eq "explicit flag" absent.explicit false)
      (eq "names" { inherit (absent) name mono propo; } (names (def "jetbrains-mono")))
      (eq "extra packages" absent.extraPackages [ ])
      (eq "font.json" absent.json null)
      (eq "font warnings" (pick absent.warnings) [ ])
      (eq "font assertions" (pick absent.failed) [ ])
      { ok = lib.all (k: builtins.elem k fira) ([ "packages" "homePackages" "activation" "json" ] ++ lib.optional (absent.system != [ ]) "system"); msg = "control: fira-code only changes ${builtins.toJSON fira}"; }
    ];

  onPlatform = build: [
    (eq "unset font.json" (build null).json null)
    (eq "non-fallback fonts when unset" (lib.filter (n: n != pkgName "jetbrains-mono") (build null).homeFonts) [ ])
    (eq "fira font.json" (build "fira-code").json (names (def "fira-code")))
    { ok = builtins.elem (pkgName "fira-code") (build "fira-code").homeFonts; msg = "fira-code not in home.packages"; }
    (has "mixed warning" "another family than main" (build { main = "fira-code"; mono = "hack"; }).warnings)
  ] ++ quiet (build "fira-code");
  failingOnPlatform = build: [
    (has "non-Nerd assertion" "is not a Nerd Font" (build "dejavu_fonts").failed)
    (has "multi-family assertion" "several families" (build "meslo-lg").failed)
  ];

  withoutMain = build:
    let
      fallback = def "jetbrains-mono";
      notSet = "constants.font.main is not set, using the fallback (jetbrains-mono).";
      expect = label: font: wanted: attrs: extraWarnings:
        let v = build font;
        in [
          (eq "${label} names" (got v) wanted)
          (eq "${label} font.json" v.json wanted)
          (eq "${label} packages" (lib.sort builtins.lessThan (attrsOfV v)) (lib.sort builtins.lessThan (map pkgName attrs)))
          (eq "${label} home fonts missing" (lib.subtractLists v.homeFonts (map pkgName attrs)) [ ])
          (eq "${label} warnings" v.warnings ([ notSet ] ++ extraWarnings))
          (eq "${label} failed assertions" v.failed [ ])
        ];
      other = role: name: "constants.font.${role}: \"${name}\" is from another family than main \"jetbrains-mono\".";
    in
    all (
      expect "mono only" { mono = "hack"; }
        (names fallback // { inherit (def "hack") mono; })
        [ "jetbrains-mono" "hack" ]
        [ (other "mono" (def "hack").mono) ]
      ++ expect "propo only" { propo = "fira-code"; }
        (names fallback // { inherit (def "fira-code") propo; })
        [ "jetbrains-mono" "fira-code" ]
        [ (other "propo" (def "fira-code").propo) ]
      ++ expect "empty set" { } (names fallback) [ "jetbrains-mono" ] [ ]
      ++ quiet (build { main = "jetbrains-mono"; })
    );

  staleness = gen:
    let
      want = map (f: attrName f.caskName) manifest;
      have = builtins.attrNames gen.fonts;
    in
    lib.optional (gen.version != release.tag_name) "version ${gen.version} != manifest ${release.tag_name}"
    ++ map (a: "${a} missing from JSON") (lib.subtractLists have want)
    ++ map (a: "${a} not in manifest") (lib.subtractLists want have)
    ++ map (a: "${a} is not a nixpkgs nerd-fonts attribute") (lib.filter (a: !(pkgs.nerd-fonts ? ${a})) have);
  malformed = gen: lib.concatLists (lib.mapAttrsToList
    (a: i:
      lib.optional (i.families == [ ]) "${a}: no families"
      ++ lib.optional (i.default != null && i.default >= builtins.length i.families) "${a}: default out of range"
      ++ lib.concatMap
        (f:
          lib.optional (!(lib.hasPrefix "share/fonts/" f.file)) "${a}: bad file ${f.file}"
          ++ lib.optional (f.advance <= 0) "${a}: bad advance"
          ++ lib.optional (f.name == null && f.mono == null && f.propo == null) "${a}: nameless family")
        i.families)
    gen.fonts);
in
{
  unset-is-fallback = all ([
    (eq "explicit flag" unset.font.explicit false)
    (eq "names" (got unset) (names (def "jetbrains-mono")))
    (eq "extra system packages" unset.font.extraPackages [ ])
    (eq "font.json" unset.json null)
    (eq "fonts added to home.packages" unset.homeFonts [ ])
  ] ++ quiet unset);

  no-definition-nixos = noDefinition nixosBase (c: c.home-manager.users.krit)
    (c: [ c.system.path c.system.build.etc ]);
  no-definition-home = noDefinition homeBase (c: c) (_: [ ]);
  no-definition-darwin = noDefinition darwinBase (c: c.home-manager.users.krit)
    (c: [ c.system.build.toplevel ]);

  explicit-fallback-same-as-unset = all ([
    (eq "names" (got explicit) (got unset))
    (eq "packages" (drvs explicit) (drvs unset))
    (eq "file" (noCtx explicit.font.file) (noCtx unset.font.file))
    (eq "casks" explicit.font.casks unset.font.casks)
    (eq "advances" [ explicit.font.advance explicit.font.propoAdvance ] [ unset.font.advance unset.font.propoAdvance ])
    (eq "font.json" explicit.json (names (def "jetbrains-mono")))
  ] ++ quiet explicit);

  different-font = all ([
    (eq "names" (got fira) (names (def "fira-code")))
    { ok = got fira != got unset; msg = "fira names equal the fallback names"; }
    (eq "packages" (attrsOfV fira) [ (pkgName "fira-code") ])
    (eq "system extra packages" (map (p: noCtx p.name) fira.font.extraPackages) [ (pkgName "fira-code") ])
    (eq "file" (noCtx fira.font.file) (noCtx "${pkgs.nerd-fonts.fira-code}/${(def "fira-code").file}"))
    (eq "advance" fira.font.advance (def "fira-code").advance)
    (eq "cask" fira.font.casks [ "font-fira-code-nerd-font" ])
    (eq "font.json" fira.json (names (def "fira-code")))
  ] ++ quiet fira);

  non-nerd-asserts = all [
    (has "message" "\"dejavu_fonts\" is not a Nerd Font" bad.failed)
    (has "fallback explained" "Unset the option to use the fallback (jetbrains-mono)" bad.failed)
    (has "choices listed" "fira-code" bad.failed)
    (eq "eval falls back" (got bad) (got unset))
  ];

  mixed-families-warn = all [
    (has "warning" "\"Hack Nerd Font Mono\" is from another family than main \"fira-code\"" mixed.warnings)
    (eq "failed assertions" mixed.failed [ ])
    (eq "names" (got mixed) ((names (def "fira-code")) // { inherit (def "hack") mono; }))
    (eq "packages" (lib.sort builtins.lessThan (attrsOfV mixed)) (lib.sort builtins.lessThan [ (pkgName "fira-code") (pkgName "hack") ]))
  ];

  unknown-variant-warns = all [
    (has "propo warning with suggestion" "constants.font.propo: \"firacode\" is not a nerd-fonts attribute" typo.warnings)
    (has "suggestion" "Did you mean: fira-code" typo.warnings)
    (has "mono warning" "constants.font.mono: \"not-a-font\"" typo.warnings)
    (eq "failed assertions" typo.failed [ ])
    (eq "names" (got typo) (names (def "fira-code")))
  ];

  missing-variant-warns = all [
    (has "warning" "has no Mono variant" noMono.warnings)
    (eq "failed assertions" noMono.failed [ ])
    (eq "mono falls to plain" noMono.font.mono (def "ubuntu").name)
  ];

  multi-family-without-family-asserts = all [
    (has "message" "has several families and no default one" multiBare.failed)
    (has "families listed" "MesloLGS Nerd Font" multiBare.failed)
  ];

  multi-family-with-family = all ([
    (eq "names" (got multi) (names (familyOf "meslo-lg" "MesloLGS Nerd Font")))
    (eq "file" (noCtx multi.font.file) (noCtx "${pkgs.nerd-fonts.meslo-lg}/${(familyOf "meslo-lg" "MesloLGS Nerd Font").file}"))
  ] ++ quiet multi);

  unknown-family = all [
    (has "warning with default" "is not a family of \"jetbrains-mono\"" badFamily.warnings)
    (eq "failed assertions with default" badFamily.failed [ ])
    (eq "default family used" (got badFamily) (names (def "jetbrains-mono")))
    (has "assertion without default" "has several families and no default one" badFamilyNoDefault.failed)
  ];

  no-main-nixos = withoutMain nixos;
  no-main-home = withoutMain home;
  no-main-darwin = withoutMain darwin;

  home-standalone = all (onPlatform home);

  darwin = all (onPlatform darwin ++ failingOnPlatform darwin ++ (
    let
      c = darwinC "fira-code";
      u = darwinC null;
      fonts = x: with x.stylix.fonts; [ monospace.name sansSerif.name serif.name ];
      f = def "fira-code";
      j = def "jetbrains-mono";
    in
    [
      (eq "stylix fira" (fonts c) [ f.name f.propo f.propo ])
      (eq "stylix unset" (fonts u) [ j.name j.propo j.propo ])
    ]
  ));

  darwin-consumers =
    let
      base = dfx.mkDarwin {
        paths = map (f: src + f) [
          "/modules/darwin/toplevel/stylix-darwin.nix"
          "/modules/common/programs/kitty.nix"
          "/modules/common/programs/zathura.nix"
          "/users/krit/common/programs/terminal-emulators/kitty.nix"
        ];
        modules = [{
          myconfig.programs.zathura.enable = true;
          myconfig.krit.programs.kitty.enable = true;
        }];
      };
      textsOf = font:
        let c = eval base font;
        in lib.mapAttrs (_: f: noCtx f.text) (lib.filterAttrs (_: f: f.enable && f.text != null) c.home-manager.users.krit.home.file);
      naming = needle: texts: builtins.attrNames (lib.filterAttrs (_: lib.hasInfix needle) texts);
      fira = textsOf "fira-code";
      wanted = (def "fira-code").name;
      consumer = file: {
        ok = builtins.any (lib.hasSuffix file) (naming wanted fira);
        msg = "${file} does not name ${wanted}";
      };
    in
    all [
      (consumer "zathura/zathurarc")
      (consumer "kitty/kitty.conf")
      (eq "files still naming the fallback" (naming "JetBrains" fira) [ ])
      { ok = naming "JetBrains" (textsOf null) != [ ]; msg = "control: unset does not mention the fallback"; }
    ];

  json-matches-manifest = all [
    (eq "stale" (staleness generated) [ ])
    (eq "malformed" (malformed generated) [ ])
  ];

  json-check-control = all [
    { ok = staleness (generated // { fonts = removeAttrs generated.fonts [ "hack" ]; }) != [ ]; msg = "removed font not detected"; }
    { ok = staleness (generated // { version = "v0.0.0"; }) != [ ]; msg = "old version not detected"; }
    { ok = malformed { fonts.x = { default = 3; families = [ ]; }; } != [ ]; msg = "malformed entry not detected"; }
  ];

  # home-manager throws on a failed assertion; the check script reads the message
  probe-home-non-nerd = (home "dejavu_fonts").json.name;
  probe-home-multi = (home "meslo-lg").json.name;
  probe-home-control = (home "fira-code").json.name;
}
