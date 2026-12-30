---
name: desktop-nix-verify-dir-shared
description: ~/.cache/nix-verify on nixos-desktop is a shared scratch copy; another session overwrote it mid-run (HEAD changed to 64aeedbb). Use a unique dir per run.
metadata:
  type: reference
---

On `nixos-desktop`, `~/.cache/nix-verify/` (the rsync target for off-laptop verification) and `~/.cache/nix-verify-results/` are NOT private to one run. On 2026-12-30 a second script (`~/.cache/nix-verify-logs/verify2.sh`, started 17:57 by another session) rsynced a different checkout into the same dir (HEAD 64aeedbb, extra uncommitted edits to agent-reach.nix and local-packages-common.nix, different flake.lock) and wrote `--out-link`s into the same results dir while my run was still going.

**Why:** results from the two runs cannot be attributed to one source tree; my laptop failure and the other run's laptop success were on different lock/source states.

**How to apply:** before a long desktop verification, check `git -C ~/.cache/nix-verify rev-parse --short HEAD` and `pgrep -fa "nix build"` for foreign builds. Prefer a unique dir (e.g. `~/.cache/nix-verify-<run-id>/`) and unique out-link names. Do not kill another session's build; report it.
