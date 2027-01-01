---
name: fixture-personal-traps
description: traps when building full personal-module NixOS fixtures on templates/tests/lib/fixture-personal.nix
metadata:
  type: feedback
---

`lib/fixture-personal.nix` (`fx.mk`, `fx.disk`) is the base for fixtures that need the real personal modules without reading a real host.

- `krit.home.base` conflicts on `home.stateVersion` with the template host: set `constants.homeStateVersion = lib.mkForce "25.11"`.
- Disk layout must override per leaf (mkOverride 90). An override on a whole `fileSystems` or entry level silently drops mount modules and `mkOverride 40` mutants of single leaves.
- `krit.services.{desktop,laptop}.local-packages` are `delib.module`s declared in `hosts/<host>/local-packages.nix`.

**Why:** each of these showed up as a confusing eval error or a control that accepted a broken mutant.
**How to apply:** when writing or extending a full-module fixture.
