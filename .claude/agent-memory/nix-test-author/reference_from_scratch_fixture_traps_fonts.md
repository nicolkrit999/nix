---
name: from-scratch-fixture-traps-fonts
description: fixtures loading font consumers need fonts.nix; standalone-home denix fixture traps; check scripts override FLAKE_ROOT
metadata:
  type: reference
---

- Any from-scratch fixture that loads a font consumer module also needs `modules/common/config/fonts.nix` next to `constants.nix`, else `attribute 'propo' missing`. When a change adds a new shared `constants.*` derivation, grep fixtures for `constants.nix`.
- denix `moduleSystem = "home"` fixture: set stateVersion/username/homeDirectory in the host's `home` block (not via `extendModules`); failed assertions throw on `.config`, so probe them from bash.
- `check-*.sh` set FLAKE_ROOT themselves: to mutation-test, run the script from a scratch copy of the tracked tree.
