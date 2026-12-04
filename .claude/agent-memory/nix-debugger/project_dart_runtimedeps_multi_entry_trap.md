---
name: dart-runtimedeps-multi-entry-trap
description: dart/flutter LD_LIBRARY_PATH wrapper traps - pre-2026-11 multi-entry runtimeDependencies string bug, and the 2026-11-30 structuredAttrs switch that quoted the path / left "$out" literal (localsend libz.so.1)
metadata:
  type: project
---

dart-fixup-hook.sh turns `runtimeDependencies` into `--suffix LD_LIBRARY_PATH` on the bin wrapper (dart:ffi ignores RUNPATH). Two historical breakages:

1. Before nixpkgs 3650b5b0 (2026-11-30) dart/flutter apps were NOT structuredAttrs: a 2+ entry list became one space-joined string, the hook tested a bogus dir, wrapper got no LD_LIBRARY_PATH. Incident 2026-11-22: localsend `runtimeDependencies = old ++ [zlib]` -> libz.so.1 not found; override removed.
2. 3650b5b0 made buildDartApplication default `__structuredAttrs = true` and extraWrapProgramArgs a list. The hook kept `\"$APPLICATION_LD_LIBRARY_PATH\"` -> literal quotes in the path, and packages' `"$out/..."` list entries stopped expanding. Fixed upstream by nixpkgs#597053 (merged 2026-12-03). Incident 2026-12-04: localsend exited 127 (libz.so.1); workaround in modules/nixos/services/localsend.nix (runtimeDependencies = [], explicit extraWrapProgramArgs with placeholder "out" + zlib).

**How to apply:** for a dart/flutter app failing to start, run the store bin and `grep LD_LIBRARY_PATH bin/<app>` - look for embedded `"` or literal `$out`. Never append to a non-empty runtimeDependencies; use a list `extraWrapProgramArgs` with `placeholder "out"`. Related: [[python-structuredattrs-default]].
