# Modules are self-sustainable

A module must install everything it needs to render or work correctly, instead of relying on some other module happening to ship it. Fonts are the canonical example.

## Rule

If a module names a font family (CSS `font-family`, hyprlock `font_family`, kitty `font_family`, an SDDM theme `Font`, a zathura `font`, ...), the module itself installs the package that provides that family:

- NixOS-level consumers (anything read from system fontconfig): `fonts.packages` in the `nixos` block.
- Home-manager consumers (waybar, swaync, hyprlock, walker, vicinae, the krit kitty layer, zathura): `home.packages = myconfig.constants.resolvedFont.packages; fonts.fontconfig.enable = true;` in the `home` block. This works on NixOS, on Darwin and in standalone home builds (`moduleSystem == "home"`).

Never write a Nerd Font family or package by name. Read both from `myconfig.constants.resolvedFont`, derived from the host's `constants.font` (see [possibilities.md](./possibilities.md)): `name`, `mono` and `propo` are the family names, `packages` provides all of them, `file` is the Regular TTF path for programs that load a file, and `advance` / `propoAdvance` (thousandths of an em) are for layouts that estimate text width. The SDDM themes are the exception: they keep their own fonts and install them.

The only exception to installing it yourself is a module that explicitly depends on another module that is guaranteed to ship the font. The always-on global list in `modules/nixos/toplevel/common-configuration-nixos.nix` counts as a provider on NixOS only; it is not loaded on Darwin or in standalone home builds, so it is not a substitute.

Duplicates across modules are harmless and intended; do not remove a module's own font package because another module also ships it. Modules that follow the stylix fonts (KDE, GNOME) need nothing, stylix installs the configured packages. The krit alacritty layer follows the stylix fonts too, except in catppuccin mode (stylix target off), where it falls back to the host font and ships that package itself. The generic `programs.kitty` / `programs.alacritty` modules name no font and install none.

The same principle applies beyond fonts (icon themes, helper binaries, runtime libraries).
