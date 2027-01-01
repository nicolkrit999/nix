---
name: scratch-copy-tracked-files-only
description: drvPath comparison in an rsync'd scratch copy without .git gives false mismatches, because untracked/ignored/empty dirs enter src = ./dir
metadata:
  type: project
---

A scratch copy of the repo made with plain rsync (no `.git`) is a `path:` flake with no git filter. Untracked, ignored and even empty folders then enter every `src = ./dir` and change drvPaths.

**Why:** 2027-01-01, the per-host font check "failed" against baseline on all three hosts only because of empty `.claude/agent-memory` folders inside `office-node/` (`claude-office-node` src). `git archive HEAD` as a control does not reveal this.

**How to apply:** copy with `git ls-files -z | rsync -a --from0 --files-from=- ./ DEST/` (working-tree content, tracked files only). On a mismatch, walk both graphs with `nix derivation show` and check the leaf `src` before blaming the config.
