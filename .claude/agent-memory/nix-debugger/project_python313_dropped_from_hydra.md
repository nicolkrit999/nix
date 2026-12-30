---
name: python313-dropped-from-hydra
description: nixpkgs 0a961f2b stopped recursing into python313Packages, so its aarch64-darwin packages are uncached; dry-run "will be built" traps when triaging a CI compile timeout
metadata:
  type: project
---

Since nixpkgs 0a961f2b (locked 2026-12-30) `python313Packages` has no `recurseIntoAttrs` (3.14 and 3.15 do), so Hydra no longer builds that set as jobs. The darwin CI build timed out compiling torch/onnxruntime/gdal for the claude skills env; the Mac host sets `claude-code-wrappers.pythonEnv = false`.

**Why:** this is a permanent upstream change, not cache lag. On x86_64-linux most of the set was still cached that day, so Linux can degrade later on a nixpkgs bump.

**How to apply:** on a sudden mass python compile, check `recurseIntoAttrs python3XX` in all-packages.nix first. For dry-run lists, pass `--option narinfo-cache-negative-ttl 0` and curl the narinfos: `nodejs-*` and `*-env` are symlink wrappers with allowSubstitutes=false, always listed as "built" but trivial.
