---
name: darwin-test-check-on-linux
description: How to pre-verify a check-*.sh for the macos-15 test leg without a Mac (bash 3.2 build, no IFD, empty store)
metadata:
  type: reference
---

macos-15 runners have bash 3.2.57 on PATH and `run-test.py` runs `bash <script>`, so darwin tests run on 3.2.

No Mac needed for most of it:
- Build GNU bash 3.2.57 (ftp.gnu.org) in the scratchpad: `nix shell nixpkgs#gcc14 nixpkgs#gnumake nixpkgs#bison`, `CC="gcc -std=gnu89 -w" ./configure --without-bash-malloc && make`.
- Run the CI command with it first on PATH: `run-test.py --platform darwin --group G --log-dir <scratch>`.
- Add `NIX_CONFIG` with `allow-import-from-derivation = false`, `eval-cache = false`, `store = <dir on /home>` plus a fresh `XDG_CACHE_HOME` (cold runner; `chmod -R u+w` before deleting).

Still unproven this way: Apple's bash build, BSD userland, the pinned darwin Nix, runner speed.
