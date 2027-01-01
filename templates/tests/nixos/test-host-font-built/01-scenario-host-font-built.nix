let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  src = /. + builtins.unsafeDiscardStringContext flake.outPath;
  lib = flake.inputs.nixpkgs.lib;
  pkgs = flake.inputs.nixpkgs.legacyPackages.x86_64-linux;
  noCtx = builtins.unsafeDiscardStringContext;
  fx = import ../../lib/fixture-host.nix flake;
  on = lib.mkOverride 10 true;

  consumers = font: catppuccin: {
    myconfig.constants.font = lib.mkOverride 10 font;
    myconfig.constants.theme.catppuccin = lib.mkOverride 10 catppuccin;
    myconfig.programs = {
      hyprland.enable = on;
      niri.enable = on;
      mango.enable = on;
      driftwm.enable = on;
      waybar-hyprland.enable = on;
      waybar-niri.enable = on;
      waybar-mango.enable = on;
      waybar-driftwm.enable = on;
      walker.enable = on;
      vicinae.enable = on;
      zathura.enable = on;
      fastfetch.enable = on;
      lazygit.enable = on;
      starship.enable = on;
    };
    myconfig.services.swaync.enable = on;
    myconfig.krit.programs.kitty.enable = on;
    myconfig.krit.programs.alacritty.enable = on;
    # stylix (int) and the alacritty module (float) both set font.size
    myconfig.stylix.targets.alacritty.enable = lib.mkOverride 10 false;
    myconfig.services.sensor-panel = { enable = on; connector = lib.mkOverride 10 "DP-9"; };
  };
  host = font: catppuccin: extra: (fx.mkNixos [ extra (consumers font catppuccin) ]).config;
  standaloneHost = font: (flake.homeConfigurations."krit@template-host-minimal".extendModules {
    modules = [ (consumers font false) ];
  }).config;

  # Theme assets and unit files: no font settings, and building them pulls whole desktops
  skipped = "(\\.config/systemd|\\.local/share/icons|\\.local/share/color-schemes|\\.local/share/qt[56]ct|\\.icons|vicinae/extensions)";
  # These keep their string context so the scripts they run exist in the sandbox
  followed = n: builtins.match ".*\\.config/(waybar-|swaync|hypr/hyprlock).*" n != null;

  describe = { c, hm ? c.home-manager.users.${c.myconfig.constants.user}, catppuccin ? false }:
    let
      resolved = c.myconfig.constants.resolvedFont;
      files = lib.filterAttrs (n: f: f.enable && builtins.match ".*${skipped}.*" n == null) hm.home.file;
      texts = lib.mapAttrs (n: f: if followed n then f.text else noCtx f.text) (lib.filterAttrs (_: f: f.text != null) files);
      paths = lib.mapAttrs (_: f: "${f.source}") (lib.filterAttrs (_: f: f.text == null) files);
      lockSources = lib.filter (s: lib.hasSuffix "no-background.conf" (noCtx s)) (hm.programs.hyprlock.settings.source or [ ]);
      isFont = p: lib.hasInfix "font" (p.name or "");
      panel = lib.findFirst (p: (p.name or "") == "sensor-panel") null (c.environment.systemPackages or [ ]);
    in
    {
      inherit (resolved) name mono propo explicit;
      inherit catppuccin;
      texts = texts // {
        dconf = noCtx (builtins.toJSON hm.dconf.settings);
        # home-manager bakes these into the vicinae package, which is too heavy to build here
        "vicinae/settings.json" = builtins.toJSON hm.programs.vicinae.settings;
      } // lib.optionalAttrs (panel != null) { sensor-panel = panel.text; }
        // lib.optionalAttrs (!(hm.programs ? vicinae && hm.programs.vicinae.enable)) { "vicinae/settings.json" = ""; };
      paths = paths // lib.listToAttrs (lib.imap0 (i: s: lib.nameValuePair "lock-theme-${toString i}" "${s}") lockSources);
      homeFonts = map (p: "${p}") (lib.filter isFont hm.home.packages);
      systemFonts = map (p: "${p}") (c.fonts.packages or [ ]);
      chosenFonts = map (p: "${p}") resolved.packages;
    };

  variant = { font, catppuccin ? false }: describe { c = host font catppuccin { }; inherit catppuccin; };

  standalone = font:
    let c = standaloneHost font;
    in describe { inherit c; hm = c; } // { standalone = true; };

  # Darwin packages cannot be built here: the settings are read at eval, the glyphs are
  # checked against the Linux build of the same font packages.
  darwinVariant = font:
    let
      dfx = import ../../lib/fixture-host-darwin.nix flake;
      c = (dfx.mkDarwin {
        paths = map (f: src + "/modules/${f}") [
          "darwin/toplevel/stylix-darwin.nix"
          "common/programs/fastfetch.nix"
          "common/programs/shells/lazygit.nix"
          "common/programs/shells/starship.nix"
        ];
        modules = [{
          myconfig.constants.font = lib.mkOverride 10 font;
          myconfig.programs.fastfetch.enable = on;
          myconfig.programs.lazygit.enable = on;
          myconfig.programs.starship.enable = on;
        }];
      }).config;
      hm = dfx.hmOf c;
      wanted = map (p: noCtx p.name) c.myconfig.constants.resolvedFont.packages;
      linux = lib.filter (p: lib.isDerivation p && builtins.elem p.name wanted) (lib.attrValues pkgs.nerd-fonts);
    in
    {
      darwin = true;
      texts = lib.mapAttrs' (n: s: lib.nameValuePair ".config/${n}" (noCtx (builtins.toJSON s))) {
        "fastfetch/config.jsonc" = hm.programs.fastfetch.settings;
        "lazygit/config.yml" = hm.programs.lazygit.settings;
        "starship.toml" = hm.programs.starship.settings;
      };
      chosenFonts = map (p: "${p}") linux;
    };

  withSpecs = host "fira-code" false {
    myconfig.krit.specializations = { entertainment.enable = on; school.enable = on; };
  };
  specs = lib.listToAttrs (map
    (n: lib.nameValuePair "spec-${n}" (describe { c = withSpecs.specialisation.${n}.configuration; } // { specialisation = true; }))
    [ "entertainment" "school" ]);

  variants = specs // {
    unset = variant { font = null; };
    fira-catppuccin = variant { font = "fira-code"; catppuccin = true; };
    meslo-family = variant { font = { main = "meslo-lg"; family = "MesloLGS Nerd Font"; }; };
    ubuntu-no-mono = variant { font = "ubuntu"; };
    mixed = variant { font = { main = "fira-code"; mono = "hack"; }; };
    comic-handwritten = variant { font = "comic-shanns-mono"; };
    pixel = variant { font = "proggy-clean-tt"; };
    standalone-home-unset = standalone null;
    standalone-home-pixel = standalone "proggy-clean-tt";
    darwin-unset = darwinVariant null;
    darwin-pixel = darwinVariant "proggy-clean-tt";
  };
in
pkgs.runCommand "host-font-built-report"
{
  nativeBuildInputs = [ pkgs.python3 pkgs.fontconfig ];
  variants = builtins.toJSON variants;
  passAsFile = [ "variants" ];
}
  ''
    export XDG_CACHE_HOME=$TMPDIR
    python3 -I ${./assert_built.py} "$variantsPath" ${src + "/modules/nixos"} ${pkgs.lazygit.src} > $out
  ''
