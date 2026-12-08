---
name: appstream-wayland-darwin-regression
description: nixpkgs appstream 1.2.3 (PR #560255, 2026-11-19) adds wayland unconditionally -> every darwin consumer (zathura) fails eval; latex/typst dev-env templates gate zathura to Linux
metadata:
  type: project
---

nixpkgs PR #560255 (appstream 1.1.3 -> 1.2.3, merged 2026-11-19) put `wayland` in appstream's buildInputs with no platform guard. On aarch64-darwin, anything that has appstream as an input (zathura via nativeBuildInputs) throws "Refusing to evaluate package 'wayland'". zathura's own meta.platforms still lists darwin, so `lib.meta.availableOn` does NOT detect it. Only `tryEval drvPath` or an isLinux guard does.

It showed up as the common-dev-env-templates failure "not instantiable: aarch64-darwin/default" for language-specific/latex and typst. The fix (2026-11-20) moved zathura and its banner check into `lib.optionals stdenv.hostPlatform.isLinux`. That gate is no longer in the repo: `templates/krit/dev-environments/language-specific/{latex,typst}/flake.nix` list zathura and its banner check unconditionally again (dropped later; if the darwin failure returns, re-add the gate).

**Why:** the PR was labelled rebuild-darwin: 0 because darwin eval broke, so Hydra never surfaced it.
**How to apply:** if another template or darwin home module fails with a wayland platform error, run `--show-trace` and look for appstream in the derivation chain. If it recurs, re-add the isLinux gate in those two templates.
