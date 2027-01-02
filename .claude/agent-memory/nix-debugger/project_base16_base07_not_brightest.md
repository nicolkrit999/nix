---
name: base16-base07-not-brightest
description: base16 base07 is NOT guaranteed to be the brightest fg (rose-pine-moon base07=56526e, 2.11:1 vs base00); and over-wallpaper text contrast is set by the wallpaper, not the scheme
metadata:
  type: project
---

Some base16 schemes break the "base05..base07 = increasingly bright foreground" ordering. rose-pine-moon (a scheme once used on nixos-laptop, now gruvbox-dark; the ordering trap is scheme-independent): base05 = base06 = e0def4, base07 = 56526e (a dark color, 2.11:1 against base00). Picking "the brightest text" with base07 gives unreadable text.

Probe on 2026-10-10 (hyprlock readability, laptop): labels drawn directly on a mid-luminance wallpaper (linear about 0.42 to 0.46) with blur 0 had a contrast of about 1.4 to 1.7:1, whatever the scheme; base00 on that same area would be about 7:1. The fix is in `modules/nixos/services/hypr/hyprlock.nix`: all UI sits in a full-height panel on the left edge (base00), the text colour is base05 or base07, whichever has the larger luma gap to base00, with a base00 shadow; the wallpaper itself is not blurred or dimmed. Waybar stays readable because it draws its own pills (base01 and others) and `modules/nixos/programs/waybar/contrast-lib.nix` picks each text colour by contrast ratio against the pill colour. It does not detect the wallpaper shade.

**Why:** both mistakes look like "pick a better stylix color", but the real fix is to control the backdrop (shape plates, shadows, background brightness/blur).

**How to apply:** for any text drawn over a wallpaper (hyprlock, SDDM, a widget), first measure the wallpaper region with `magick ... -colorspace RGB -crop WxH+X+Y -grayscale Rec709Luminance -format '%[fx:mean]'`. Don't assume base07 is the brightest color. Work out which side is light from the luminance of base00 against base05, not from a fixed index.
