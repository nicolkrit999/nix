let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else throw "FLAKE_ROOT is not set";
  flake = builtins.getFlake "path:${flakeRoot}";
  inherit (flake.inputs.nixpkgs) lib;
  fx = import ../../lib/fixture-host.nix flake;

  twin = modules: (fx.mkNixos modules).config;
  on = path: lib.setAttrByPath ([ "myconfig" ] ++ path ++ [ "enable" ]) true;
  common = on [ "krit" "services" "flatpak-common" ];
  desktop = on [ "krit" "services" "desktop" "flatpak" ];
  laptop = on [ "krit" "services" "laptop" "flatpak" ];
  appimagesCommon = on [ "krit" "services" "appimages-common" ];

  idOf = p: if builtins.isString p then p else p.appId;
  ids = c: map idOf c.services.flatpak.packages;
  optIds = c: map idOf c.myconfig.programs.flatpak.packages;
  dups = xs: lib.filter (x: lib.count (y: y == x) xs > 1) xs;
  remoteNames = c: map (r: r.name) c.services.flatpak.remotes;
  pnames = c: map lib.getName c.environment.systemPackages;
  apps = c: map (a: a.pname) c.myconfig.programs.appimages.apps;
  missing = c: lib.filter (n: !(builtins.elem n (pnames c))) (apps c);

  ok = "ok";
  check = cond: detail: if cond then ok else "FAIL: ${detail}";
  show = builtins.toJSON;
  eq = what: got: want: check (got == want) "${what}: got ${show got}, expected ${show want}";
  all = xs: let bad = lib.filter (x: x != ok) xs; in if bad == [ ] then ok else builtins.head bad;

  none = twin [ ];
  hostOnly = twin [ desktop ];
  laptopOnly = twin [ laptop ];
  commonOnly = twin [ common ];
  both = twin [ desktop common ];
  allThree = twin [ desktop laptop common ];
  dupCommonId = builtins.head (ids commonOnly);
  dupHost = twin [ common { myconfig.programs.flatpak.packages = [ dupCommonId ]; } ];
  noContributor = twin [{ myconfig.programs.flatpak.packages = [ "org.example.Direct" ]; }];
  noContributorApps = twin [{ myconfig.programs.appimages.apps = (twin [ appimagesCommon ]).myconfig.programs.appimages.apps; }];
  appsOnly = twin [ appimagesCommon ];
in
{
  check-no-contributor-flatpak-off = all [
    (eq "myconfig.programs.flatpak.enable" none.myconfig.programs.flatpak.enable false)
    (eq "services.flatpak.enable" none.services.flatpak.enable false)
    (eq "services.flatpak.packages" (ids none) [ ])
  ];

  check-contributor-enable-flag-is-the-gate = all [
    (eq "options set but nobody enabled: services.flatpak.enable" noContributor.services.flatpak.enable false)
    (eq "options set but nobody enabled: packages" (ids noContributor) [ ])
  ];

  check-host-only-enables-flatpak = all [
    (eq "myconfig.programs.flatpak.enable" hostOnly.myconfig.programs.flatpak.enable true)
    (eq "services.flatpak.enable" hostOnly.services.flatpak.enable true)
    (eq "packages passed through" (ids hostOnly) (optIds hostOnly))
  ];

  check-host-packages-reach-services-flatpak = all [
    (check (optIds laptopOnly != [ ]) "the laptop contributor defines no packages, the pass-through check below would be vacuous")
    (eq "services.flatpak.enable" laptopOnly.services.flatpak.enable true)
    (eq "packages passed through" (ids laptopOnly) (optIds laptopOnly))
  ];

  check-common-only-enables-flatpak = all [
    (eq "myconfig.programs.flatpak.enable" commonOnly.myconfig.programs.flatpak.enable true)
    (eq "services.flatpak.enable" commonOnly.services.flatpak.enable true)
    (check (ids commonOnly != [ ]) "common contributor installs nothing")
    (eq "packages passed through" (ids commonOnly) (optIds commonOnly))
  ];

  check-both-merge-without-duplicates = all [
    (eq "services.flatpak.enable" both.services.flatpak.enable true)
    (eq "merged packages" (lib.sort (a: b: a < b) (ids both)) (lib.sort (a: b: a < b) (ids hostOnly ++ ids commonOnly)))
    (eq "duplicate package ids" (dups (ids both)) [ ])
    (eq "duplicate package ids with all three contributors" (dups (ids allThree)) [ ])
    (eq "all three: packages of every contributor present" (lib.sort (a: b: a < b) (ids allThree)) (lib.sort (a: b: a < b) (ids laptopOnly ++ ids commonOnly)))
  ];

  check-control-duplicate-is-detected = check
    (dups (ids dupHost) != [ ])
    "a second contributor repeating a package id was not reported by the duplicate filter";

  check-update-auto-passed-through = all [
    (eq "update.auto.enable" both.services.flatpak.update.auto.enable both.myconfig.programs.flatpak.update.auto.enable)
    (eq "update.auto.onCalendar" both.services.flatpak.update.auto.onCalendar both.myconfig.programs.flatpak.update.auto.onCalendar)
    (eq "common turns update.auto on" both.services.flatpak.update.auto.enable true)
    (eq "common-less host keeps update.auto off" hostOnly.services.flatpak.update.auto.enable false)
  ];

  check-remotes-passed-through-when-set = all [
    (check (builtins.elem "flathub" (remoteNames both)) "flathub remote missing from services.flatpak.remotes: ${show (remoteNames both)}")
    (eq "remotes passed through" (remoteNames both) (map (r: r.name) both.myconfig.programs.flatpak.remotes))
    (check (remoteNames both != remoteNames none) "remotes equal the nix-flatpak default, so the pass-through check cannot tell them apart")
  ];

  check-remotes-untouched-when-empty = all [
    (eq "myconfig remotes of the host-only twin" hostOnly.myconfig.programs.flatpak.remotes [ ])
    (eq "services.flatpak.remotes" hostOnly.services.flatpak.remotes none.services.flatpak.remotes)
    (check (hostOnly.services.flatpak.remotes != [ ]) "nix-flatpak default remotes are empty, so the check could not see a module forcing []")
  ];

  check-overrides-passed-through = all [
    (eq "devtoolbox override" both.services.flatpak.overrides.settings."me.iepure.devtoolbox".Context.filesystems [ "home" ])
    (eq "override app ids" (builtins.attrNames both.services.flatpak.overrides.settings) (builtins.attrNames both.myconfig.programs.flatpak.overrides))
    (eq "no overrides without common" hostOnly.services.flatpak.overrides.settings { })
  ];

  check-appimages-common-enables-appimages = all [
    (eq "none: programs.appimages.enable" none.myconfig.programs.appimages.enable false)
    (eq "none: apps" (apps none) [ ])
    (eq "common: programs.appimages.enable" appsOnly.myconfig.programs.appimages.enable true)
    (check (apps appsOnly != [ ]) "appimages-common defines no apps")
    (eq "common: apps missing from systemPackages" (missing appsOnly) [ ])
  ];

  check-appimages-options-without-enable-install-nothing = all [
    (check (apps noContributorApps != [ ]) "control apps are empty, the check would be vacuous")
    (eq "apps defined but module disabled: missing from systemPackages" (missing noContributorApps) (apps noContributorApps))
  ];

  check-appimages-and-flatpak-independent = all [
    (eq "appimages-common leaves flatpak off" appsOnly.services.flatpak.enable false)
    (eq "flatpak-common leaves appimages off" commonOnly.myconfig.programs.appimages.enable false)
  ];
}
