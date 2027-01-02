---
name: proving-no-real-host-dependency
description: how to prove a fixture test reads no real host - scratch repo copy with real host default.nix stubbed to `nixos = _: throw`; deleting host dirs does not work
metadata:
  type: reference
---

Copy the tracked working tree to the scratchpad, replace `hosts/nixos-{desktop,laptop}/default.nix` with a stub `delib.host` (name, type, homeManagerSystem, `nixos = _: throw "..."`) and `system.nix` with a name-only stub, then run the check scripts with `FLAKE_ROOT` on the copy.

Deleting the host dirs does not work: flake.nix's clone hosts (`cloneHosts`) extend the `nixos-desktop` / `nixos-laptop` configs.

Variant that keeps text lints of host sources working: only rewrite `delib.host {` to `delib.host ((x: x // { myconfig = _: throw "REALHOST"; }) {` (plus the closing paren), then `tryEval` every check; only intentional real-data checks may throw.

Related trap: a fixture must not set a list option with `mkForce` if a control later narrows it with `mkForce` (equal priorities merge).
