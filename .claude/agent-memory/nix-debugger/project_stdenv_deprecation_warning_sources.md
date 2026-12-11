---
name: stdenv-deprecation-warning-sources
description: How the "stdenv.isLinux is deprecated" warnings on nixos-desktop were traced and cleared (2026-12-11), plus the bisect recipe when abort-on-warn alone can't
metadata:
  type: project
---

On 2026-12-11 the nixos-desktop toplevel eval had 6 `stdenv.isLinux is deprecated` warnings; all are now cleared (0 on desktop and laptop):
5 came from the repo's own `modules/common/programs/uxplay.nix` (fixed: `pkgs.stdenv.hostPlatform.isLinux`), 1 from input `concord`
(`nix/package.nix`, unfixed upstream; cleared by the local patch in `modules/nixos/programs/concord.nix`, see the user memory
`project_concord_stdenv_islinux_patch_workaround`). helium's deprecated code is still upstream but silent on desktop (helium disabled).

**Why:** the orchestrator memory of 2026-11-02 blamed only inputs; the repo-local source was new.

**How to apply:** a new `stdenv.is*` warning is first suspected in repo code (`grep -rn 'stdenv\.is' --include=*.nix`). `--option abort-on-warn true`
stops at the stylix release-mismatch warning once the first stdenv one is gone ([[stylix-hm-release-mismatch-warning]]), so bisect by copying
tracked files to scratchpad, evaluating `path:<copy>` with `--override-input <name> path:<sed-patched copy>`, and counting `grep -c 'stdenv\.is'`.
