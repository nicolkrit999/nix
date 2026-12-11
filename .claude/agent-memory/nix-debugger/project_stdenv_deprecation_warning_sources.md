---
name: stdenv-deprecation-warning-sources
description: Sources of "stdenv.isLinux is deprecated" warnings on nixos-desktop eval (2026-12-11) and why abort-on-warn alone can't bisect them
metadata:
  type: project
---

As of 2026-12-11 the nixos-desktop toplevel eval prints 6 `stdenv.isLinux is deprecated` warnings: 5 from the repo's own
`modules/common/programs/uxplay.nix` (`lib.mkIf pkgs.stdenv.isLinux`, added in a1e63c0e), 1 from input `concord`
(`nix/package.nix` lines 38/48/97, unfixed at upstream HEAD 98a44d5 == locked). helium (gitlab ntgn/helium-flake, HEAD == locked,
still unfixed) and emacs-overlay (now clean) do NOT fire on desktop (helium/doom disabled there).

**Why:** the orchestrator memory of 2026-11-02 listed concord/helium/emacs-overlay as the only sources; the repo-local one is new.

**How to apply:** `--option abort-on-warn true` stops at the stylix release-mismatch warning once the first stdenv one is gone
([[stylix-hm-release-mismatch-warning]]), so bisect by copying tracked files to scratchpad, evaluating `path:<copy>` with
`--override-input <name> path:<sed-patched copy>`, and counting `grep -c 'stdenv\.is'`.
