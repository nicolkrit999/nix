---
name: drv-readfile-needs-context
description: readFile of a .drv path taken from getContext must re-attach context via appendContext, or Determinate Nix (CI) fails with "path does not exist"
metadata:
  type: feedback
---

Read a `.drv` taken from `builtins.getContext` only as `builtins.readFile (builtins.appendContext d { ${d} = { path = true; }; })`.

**Why:** CI's Determinate Nix 3.24.5 writes drvs lazily; a context-free path may not be on disk yet. Local Nix and a warm store hide it.

**How to apply:** any new scenario reading derivation text. To reproduce, use a scratch repo copy with a random seed in the derivation text (fresh drv), Determinate `nix` on PATH and `NIX_CONFIG="eval-cores = 0"`. It is a race: one clean control run proves nothing.
