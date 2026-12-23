---
name: sddm-label-contrast-probe
description: SDDM pixie/astronaut custom-wallpaper label readability (implemented) - build-time imagemagick failing-pixel share, not mean luma; test controls edit inside anchored QML blocks; awk printf redirect trap
metadata:
  type: project
---

Smart label colours are implemented in modules/nixos/services/sddm/ (sddm-pixie.nix `measureAndPatch` + `paletteAwk`, sddm-astronaut.nix), covered for pixie by templates/tests/nixos/test-sddm-pixie-readability.

- sddm-pixie.nix edits the upstream theme.conf in place with `setKey` (replace a `key=` line or append), so upstream keys it does not set survive. It always writes `accentColor`, `fontFamily` and `use24HourClock`; with a `background` it also writes `autoColor=false`, `textColor`, `backgroundColor` and a palette accent. Without one, upstream `autoColor=true` stays.
- sddm-astronaut is always the "patched" derivation (`Font` is always injected). The form column is width/2.5 (`FormPosition` left/center/right). The stylix block auto-enables only when `background` is set.
- Build-time analysis inside the theme derivation needs no IFD: `imagemagick` (`img[0]` handles gif), `ffmpeg-headless -frames:v 1` for video.
- Mean luminance is unreliable on high-variance images: use the share of failing pixels and include the theme's own dim overlay.

Traps: the pixie test's controls mutate the BUILT QML with regexes, so a module value change can silently break one ("mutation pattern not found"); edit inside the anchored block (`edit_in_block`). In awk, `printf "%f", x > y ? a : b` is an OUTPUT REDIRECT to a file named y: parenthesise the ternary.

**Why:** the measurement approach and both traps cost a probe to find.
**How to apply:** read these before changing SDDM label colours or the readability test.
