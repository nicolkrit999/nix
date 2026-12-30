---
name: bumping-nix-pins
description: Use this skill to update the ROUTINE version pins of this repo (GitHub tags/revs, fetchurl hashes, flatpak Craft bundles, AppImages, Raycast extensions, PyPI wheels, yazi/ranger plugins, CRX, proton-drive CLI, sddm-pixie, agent-reach parts, agent-floor) using references/inventory.md. Triggers: 'bump pins', 'update the pinned versions', 'new versions of our flatpaks/appimages/plugins', 'refresh the hashes', 'check for new releases of what we pin', 'update the craft apps'. Also covers the dev-environment templates (language versions and their template flake.lock files), ONLY when the user asks for them ('update the dev environments', 'bump the dev shells', 'are our dev envs on the latest python/java/go'); a plain 'bump pins' skips them. Workaround pins (override/overlay/upstream bug) belong to auditing-nix-workarounds. Does NOT diagnose a failing build (use debugging-nix-failures) or bump the root flake.lock/nixpkgs.
---

# Bumping Nix Pins

Routine pin = pinned only because Nix needs a fixed version + hash, with no
upstream bug behind it. Dev-environment templates (section O) are covered only on request. Workaround pins are the job of `auditing-nix-workarounds`
and must never change here. The inventory is authoritative: do not re-discover.

The repo CLAUDE.md forbids doing research, builds or edits in the main loop. This
chat only frames batches, dispatches agents and loops (agents cannot call each other):
upstream lookups -> `nix-package-researcher`, edits -> `nix-config-architect`,
verification -> `nix-checker`, failures -> `nix-debugger`.

## Files

- `references/inventory.md` - the INCLUDED entries (file, current version, upstream source, hashes, couplings) and the EXCLUDED list with reasons. Read it fully first.
- `references/recipes.md` - per-source-type how-to (GitHub tag/rev, PyPI wheel, npm/go hashes, CRX, Raycast, flatpak bundle, proton, fake-hash trick, SRI rules).

## Procedure

**0. Resource check.** `bash .claude/skills/_shared/resource-check.sh`, apply per `_shared/resource-check.md` (cap heavy agents, pass `nix_flags`, ~60 agents max per run). Sync first: fetch and fast-forward `develop` (memory: sync remote before local work).

**1. Drift check (cheap).** grep the repo for `fetchFromGitHub|fetchurl|fetchCrx|fetchzip|fetchTarball|fetchgit|sha256 =|hash =|npmDepsHash|vendorHash|cargoHash` in `*.nix` and compare file paths against the inventory (INCLUDED + EXCLUDED). Anything uncovered is reported as "uncategorised" in the final report and never bumped. Do not classify it yourself beyond that.

**2. Research.** Dispatch `nix-package-researcher` (read-only) per batch (see inventory batch ids) to find the newest version per entry using the recipes. Output a table: entry, current, latest, release date, notes (breaking changes, required companions). Skip entries already latest. Report-only entries (lanzaboote) end here.

**3. Edit.** Per batch with updates, dispatch `nix-config-architect` with the table and the recipes. It changes version/rev/tag, recomputes every listed hash (SRI form), updates the coupled spots named in the inventory (version comments, duplicated host files, postPatch, version strings). It never touches EXCLUDED items or `stateVersion`. `git add` any new file.

**4. Verify.** Dispatch `nix-checker` per batch: real `nix build` of the affected toplevels or derivations (dry-builds miss hash and patch breakage), plus only the tests the change can affect (memory: test selection = affected only). Independent batches can verify in parallel up to `max_parallel_agents`. On failure send the verbatim error to `nix-debugger`, then re-check. If an entry still fails after ~2 rounds, revert just that entry (restore its old lines) and report it; keep the rest of the batch.

**5. Guard (mandatory, last).** Run `git diff --name-only` and `git diff` and check:
- every changed hunk belongs to an INCLUDED entry (or its listed coupled spot);
- no hunk touches an EXCLUDED item, an overlay, `mkForce`, `flake.lock`, or any `stateVersion` (a requested section O run may change the template `flake.lock` files and the template overlays that select a version);
- duplicated host entries (flatpak lists, actual AppImage, raycast hashes) are identical on laptop and desktop;
- all hashes are SRI (`sha256-...`).
Any violation: revert that hunk, report it. Do not commit unless the user asks.

**6. Report.** Table: entry | old -> new | verified (build/tests) | skipped/reverted reason. Add: uncategorised drift findings, report-only items, and reminders: update memory notes whose facts changed (e.g. `project_agent_reach_workarounds`, `project_agent_floor_pinned_build`) and, per CLAUDE.md, docs if a documented feature changed. Never describe fixes in docs.

## Dev environments (inventory section O, on request only)

Run it only when the user asks for the dev environments; a plain "bump pins" skips
section O, and step 1's drift check does not apply to it. When it is asked for, it is
the one exception to "no `flake.lock`" (steps 3 and 5): the template lock files under
`templates/krit/dev-environments/` are updated, the root `flake.lock` never is.
The delegation is the same as above; the resource check, sync, report and commit rules
also apply.

**Decide at run time.** Read each upstream source listed in `recipes.md` to find the
newest final release and, where upstream has one, the current LTS. Do not rely on
the versions written in this skill or in memory.

**Label rules.**
- Never invent a label or alias. `latest`, `stable` and `lts` must be literally true
  per upstream; no `lts` where upstream has no LTS. Version shells are named by
  version (`py314`), `default` is the unlabeled one.
- Comments, shell names, descriptions and test expectations move with the version.
- An unlabeled pin tracks the newest final release that works; a pin labelled LTS
  tracks the newest LTS.
- If nixpkgs does not have or cannot build that release, keep the previous pin and
  report it. Never relabel an old version to make the label fit.
- A momentary workaround (filter, `markUnbroken`, permit) gets its own project
  memory with a removal condition; delete the memory when the workaround goes.

**Locks.** `nix flake update` inside each template that has a tracked lock. Compare
its nixpkgs rev with the root lock's (`root.inputs.nixpkgs`, not the node named
`nixpkgs`) and report any difference. Templates without a tracked lock get none.

**Verification** (by `nix-checker`; full recipe in `recipes.md`): a fresh `mktemp -d`
run dir under `~/.cache/devenv-check/`, HOME and tool caches inside it, eval of every
shell, dry-run, then enter each shell and check the reported versions. Stop before
large local compiles and report them. No `--profile`, result links or direnv. Clean
up only what the run created. Also run the test named in section O.

## Batches and limits

Batch ids are in the inventory (O only on request). Desktop may run up to the resource-check cap; on the laptop run batches sequentially. The vicinae Raycast batch (rev bump invalidates all hashes) and sddm-pixie (patch breakage risk) are the expensive ones: run them last and alone.
