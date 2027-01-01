let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  lib = flake.inputs.nixpkgs.lib;

  src = /. + builtins.unsafeDiscardStringContext flake.outPath;
  commonYaml = src + "/users/krit/common/sops/krit-common-secrets-sops.yaml";

  fixtureHosts = flake.inputs.denix.lib.configurations {
    moduleSystem = "darwin";
    homeManagerUser = "krit";
    extensions = with flake.inputs.denix.lib.extensions; [
      args
      (base.withConfig {
        args.enable = true;
        rices.enable = false;
      })
    ];
    specialArgs = {
      inherit (flake) inputs;
      moduleSystem = "darwin";
    };
    paths = map (p: src + p) [
      "/templates/tests/darwin/test-minimal-defaults/shared/host-minimal-darwin.nix"
      "/modules/common"
      "/modules/darwin"
      "/users/krit/common"
      "/users/krit/darwin"
    ];
    exclude = [ (src + "/users/krit/common/programs/gui-programs/librewolf/profiles") ];
  };

  host = fixtureHosts.minimal-darwin.extendModules {
    modules = [
      ({ lib, ... }: {
        homebrew.casks = [ "tailscale-app" ];
        sops.defaultSopsFile = commonYaml;
        sops.age.keyFile = "/Users/krit/.config/sops/age/keys.txt";
        environment.variables.SOPS_AGE_KEY_FILE = "/Users/krit/.config/sops/age/keys.txt";

        myconfig = {
          constants = {
            terminal.name = "kitty";
            shell = "fish";
            browser = "";
            editor = "nvim";
            fileManager = "yazi";
          };
          cachix = { enable = true; push = true; authTokenPath = "/run/secrets/cachix-push-token"; };
          attic = {
            enable = true;
            push = true;
            serverUrl = "http://attic.example:8081";
            cacheName = "fixture-cache";
            publicKey = "fixture-cache:AAAA=";
            authTokenPath = "/run/secrets/attic-push-token";
          };
          nh.enable = true;
          nix-sweeps.enable = false;
          home-packages.enable = true;
          stylix.enable = true;
          programs = lib.genAttrs [
            "bat"
            "obs"
            "direnv"
            "eza"
            "fastfetch"
            "comma"
            "git"
            "lazygit"
            "starship"
            "tmux"
            "fzf"
            "zoxide"
            "nix-alias-browser"
            "agent-reach"
            "claude-code"
            "npm"
            "pay-respects"
            "shell-aliases"
          ]
            (_: { enable = true; }) // { shell-env.javaHome = true; agent-reach = { enable = true; browserChannels = false; }; };
          darwin.services.external = { dotfiles.enable = true; dotfiles-private.enable = true; };
          krit = {
            commonSopsSecrets.enable = true;
            programs = {
              discord.enable = true;
              neovim.enable = true;
              shell-aliases.enable = true;
              claude-code-personal.enable = true;
              claude-code-wrappers = { enable = true; pythonEnv = false; };
              kitty.enable = true;
            };
            services = {
              nas = {
                Krits-MacBook-Pro-borg-backup.enable = true;
                opencloud.enable = true;
                smb.enable = true;
              };
              local-packages-common.enable = true;
              npm-common.enable = true;
              network-tools.enable = true;
            };
            home.base.enable = true;
            system = {
              git-ssh-signing.enable = true;
              ssh-config = { enable = true; gatewayAlias = true; };
            };
          };
        };
      })
    ];
  };
  variant = host.extendModules {
    modules = [
      ({ lib, ... }: {
        myconfig.krit.programs.librewolf.enable = lib.mkForce true;
        myconfig.krit.programs.firefox.enable = lib.mkForce true;
        myconfig.programs.thunderbird.enable = lib.mkForce true;
      })
    ];
  };

  hasNixos = flake.nixosConfigurations != { };
  forceBrowsers = { lib, ... }: {
    myconfig.krit.programs.librewolf.enable = lib.mkForce true;
    myconfig.krit.programs.firefox.enable = lib.mkForce true;
  };
  linuxNixos = flake.nixosConfigurations.template-host-minimal.extendModules { modules = [ forceBrowsers ]; };
  linuxStandalone = flake.homeConfigurations."krit@template-host-minimal".extendModules { modules = [ forceBrowsers ]; };

  user = host.config.myconfig.constants.user;
  hostSourceDir = src + "/hosts/Krits-MacBook-Pro";
  hostSources = lib.filterAttrs (n: _: lib.hasSuffix ".nix" n) (builtins.readDir hostSourceDir);
  sourceHits = texts: builtins.attrNames (lib.filterAttrs (_: t: lib.hasInfix linuxHome t) texts);
  linuxHome = "/home/";

  strs = attrs: lib.filterAttrs (_: v: builtins.isString v) attrs;
  hmOf = config: config.home-manager.users.${user};

  fileTexts = config: lib.filterAttrs (_: t: t != null) (lib.mapAttrs (_: f: f.text or null) (hmOf config).home.file);
  xdgTexts = config: lib.filterAttrs (_: t: t != null) (lib.mapAttrs (_: f: f.text or null) (hmOf config).xdg.configFile);
  sessionVars = config: strs (lib.mapAttrs (_: v: if builtins.isString v || builtins.isInt v then toString v else null) (hmOf config).home.sessionVariables);
  hmActivation = config: lib.mapAttrs (_: a: a.data) (hmOf config).home.activation;
  sysActivation = config: lib.mapAttrs (_: a: a.text) (lib.filterAttrs (n: a: n != "script" && a ? text) config.system.activationScripts);
  sysEnv = config: strs config.environment.variables;
  sopsTemplatePaths = config: lib.mapAttrs (_: t: t.path) config.sops.templates;

  hits = set: builtins.attrNames (lib.filterAttrs (_: t: lib.hasInfix linuxHome t) set);

  check = name: cond: detail:
    if cond then "ok" else "FAIL: ${name}: ${detail}";

  checkClean = name: found:
    check name (found == [ ]) "Linux home path in ${builtins.toJSON found}";

  checkNonEmpty = name: set:
    check name (builtins.length (builtins.attrNames set) > 0) "swept set is empty, sweep is vacuous";

  baseHm = hmOf host.config;
  varHm = hmOf variant.config;
  homeDir = baseHm.home.homeDirectory;

  profileSettings = prog: builtins.toJSON (lib.mapAttrs (_: p: p.settings) varHm.programs.${prog}.profiles);
  varUserJs = lib.filterAttrs (n: _: lib.hasSuffix "/user.js" n && (lib.hasPrefix "Library/Application Support/LibreWolf" n || lib.hasPrefix "Library/Application Support/Firefox" n)) (fileTexts variant.config);

  browserHomeCheck = label: hm: expectedHome:
    let
      settings = prog: lib.mapAttrs (_: p: p.settings) hm.programs.${prog}.profiles;
      dirs = prog: lib.concatMap (s: [ s."browser.download.dir" or "" s."browser.download.lastDir" or "" ]) (builtins.attrValues (settings prog));
      want = "${expectedHome}/Downloads";
      wrongDirs = builtins.filter (d: d != want) (dirs "librewolf" ++ dirs "firefox");
    in
    check "${label}: browser paths follow the platform home (${expectedHome})"
      (hm.home.homeDirectory == expectedHome
        && dirs "librewolf" != [ ] && dirs "firefox" != [ ]
        && wrongDirs == [ ])
      "home=${hm.home.homeDirectory} wrongDirs=${builtins.toJSON wrongDirs}";
in
{
  check-linux-nixos-browser-home = if hasNixos then browserHomeCheck "nixos HM" (hmOf linuxNixos.config) "/home/${user}" else "ok";
  check-linux-standalone-browser-home = if hasNixos then browserHomeCheck "standalone home" linuxStandalone.config "/home/${user}" else "ok";
  check-variant-browser-home = browserHomeCheck "darwin HM" varHm "/Users/${user}";

  check-base-home-dir = check "HM home.homeDirectory is a Darwin home" (lib.hasPrefix "/Users/" homeDir) "got ${homeDir}";

  check-base-file-texts = checkClean "base: no ${linuxHome} in home.file texts" (hits (fileTexts host.config));
  check-base-file-texts-nonvacuous = checkNonEmpty "base: home.file text sweep covers files" (fileTexts host.config);
  check-base-xdg-texts = checkClean "base: no ${linuxHome} in xdg.configFile texts" (hits (xdgTexts host.config));
  check-base-session-vars = checkClean "base: no ${linuxHome} in home.sessionVariables" (hits (sessionVars host.config));
  check-base-hm-activation = checkClean "base: no ${linuxHome} in home.activation" (hits (hmActivation host.config));
  check-base-sys-activation = checkClean "base: no ${linuxHome} in system.activationScripts" (hits (sysActivation host.config));
  check-base-sys-env = checkClean "base: no ${linuxHome} in environment.variables" (hits (sysEnv host.config));
  check-base-sops-template-paths = checkClean "base: no ${linuxHome} in sops.templates paths" (hits (sopsTemplatePaths host.config));
  check-base-sys-activation-control =
    check "control: system.activationScripts sweep sees a /Users path"
      (builtins.any (t: lib.hasInfix "/Users/" t) (builtins.attrValues (sysActivation host.config)))
      "no activation script mentions /Users, sweep may be vacuous";
  check-base-nh-flake =
    check "programs.nh.flake lives under home.homeDirectory"
      (lib.hasPrefix "${homeDir}/" baseHm.programs.nh.flake)
      "flake=${baseHm.programs.nh.flake}, home=${homeDir}";

  check-host-sources-no-linux-home =
    checkClean "mac host sources: no ${linuxHome}" (sourceHits (lib.mapAttrs (n: _: builtins.readFile (hostSourceDir + "/${n}")) hostSources));
  check-host-sources-control =
    check "control: the mac host source scan reads files and flags a Linux path"
      (hostSources != { } && sourceHits { "mutant.nix" = "path = \"${linuxHome}krit\";"; } == [ "mutant.nix" ])
      "sources=${builtins.toJSON (builtins.attrNames hostSources)}";

  check-variant-control =
    check "control: variant activates librewolf + firefox on Darwin"
      (variant.config.myconfig.krit.programs.librewolf.enable
        && variant.config.myconfig.krit.programs.firefox.enable
        && varHm.programs.librewolf.enable
        && varHm.programs.firefox.enable
        && varHm.programs.librewolf.profiles ? default
        && varHm.programs.librewolf.profiles ? privacy
        && builtins.length (builtins.attrNames varUserJs) >= 3)
      "variant did not activate the browser modules (userJs=${builtins.toJSON (builtins.attrNames varUserJs)})";

  check-variant-file-texts = checkClean "variant: no ${linuxHome} in home.file texts" (hits (fileTexts variant.config));
  check-variant-xdg-texts = checkClean "variant: no ${linuxHome} in xdg.configFile texts" (hits (xdgTexts variant.config));
  check-variant-session-vars = checkClean "variant: no ${linuxHome} in home.sessionVariables" (hits (sessionVars variant.config));
  check-variant-hm-activation = checkClean "variant: no ${linuxHome} in home.activation" (hits (hmActivation variant.config));
  check-variant-sops-template-paths = checkClean "variant: no ${linuxHome} in sops.templates paths" (hits (sopsTemplatePaths variant.config));
  check-variant-sops-template-control =
    check "control: variant sops.templates sweep sees a path under /Users"
      (builtins.any (p: lib.hasPrefix "/Users/" p) (builtins.attrValues (sopsTemplatePaths variant.config)))
      "paths ${builtins.toJSON (sopsTemplatePaths variant.config)}";
  check-variant-sys-activation = checkClean "variant: no ${linuxHome} in system.activationScripts" (hits (sysActivation variant.config));
  check-variant-firefox-user-js =
    checkClean "variant: no ${linuxHome} in Firefox/LibreWolf user.js" (hits varUserJs);
  check-variant-librewolf-settings =
    check "variant: no ${linuxHome} in programs.librewolf profile settings" (!lib.hasInfix linuxHome (profileSettings "librewolf")) "found in ${profileSettings "librewolf"}";
  check-variant-firefox-settings =
    check "variant: no ${linuxHome} in programs.firefox profile settings" (!lib.hasInfix linuxHome (profileSettings "firefox")) "found in ${profileSettings "firefox"}";

  check-variant-no-policy-wrapper =
    check "variant: librewolf is the stock package, no policy root, no policies"
      (lib.getName varHm.programs.librewolf.package == "librewolf"
        && !(varHm.programs.librewolf.package ? text)
        && !(varHm.home.file ? ".librewolf-policyroot/distribution/policies.json")
        && varHm.programs.librewolf.policies == { })
      "package=${lib.getName varHm.programs.librewolf.package} files=${builtins.toJSON (builtins.filter (lib.hasInfix "policyroot") (builtins.attrNames varHm.home.file))} policies=${builtins.toJSON varHm.programs.librewolf.policies}";
}
