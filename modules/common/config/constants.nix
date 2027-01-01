{ delib, lib, ... }:
delib.module {
  name = "constants";

  options =
    with delib;
    moduleOptions {
      gitUserName = strOption "";
      gitUserEmail = strOption "";

      shell = enumOption [ "bash" "fish" "zsh" ] "bash";
      editor = strOption "nano";

      terminal = {
        name = strOption "alacritty";
        cursorStyle = strOption "block"; # block, beam, underline
        cursorBlink = boolOption true; # Blinking cursor (true = better UX for locating cursor)
        cursorBeamWidth = floatOption 3.0; # Beam cursor width in pixels (converted per terminal)
        fontSize = floatOption 11.0; # Font size in pt, shared by kitty and alacritty (per-program fontSize overrides it)
        animation = boolOption true; # Enable transient prompt animation on command execution
      };

      theme = {
        polarity = strOption "dark";
        base16Theme = strOption "catppuccin-mocha";
        catppuccin = boolOption false;
        catppuccinFlavor = strOption "mocha";
        catppuccinAccent = strOption "mauve";
      };

      nixImpure = boolOption false; # NixOS/Darwin rebuild aliases use nixos-rebuild/darwin-rebuild --impure instead of nh; home aliases append --impure (home-manager, nix flake check)

      flakeDir = strOption "nix"; # Flake checkout, relative to the user's home

      # Host font, as nixpkgs `nerd-fonts` attribute names: "fira-code", or { main; family; propo; mono; }. null = fallbackFont.
      font = lib.mkOption {
        type = lib.types.nullOr (lib.types.either lib.types.str (lib.types.submodule {
          options = {
            main = allowNull (strOption null); # null = fallbackFont
            family = allowNull (strOption null); # family inside a multi-family main package
            propo = allowNull (strOption null);
            mono = allowNull (strOption null);
          };
        }));
        default = null;
      };
      fallbackFont = strOption "jetbrains-mono";

      resolvedFont = lib.mkOption {
        type = lib.types.attrs;
        readOnly = true;
        internal = true;
        description = "Derived from font in fonts.nix: effective family names, packages and Regular font file";
      };
    };
}
