# test-screenshot-folder-consistency

Asserts that every DE/WM/shell that can take screenshots resolves to the same destination folder (exact, case-sensitive), so e.g. `Screenshots` vs `screenshots` drift between desktops cannot come back.

## Run

Via the suite runner (from the repo root): `bash templates/tests/run-tests.sh --only nixos-screenshot-folder-consistency` (name as shown by `--list`); the direct command is below.

```bash
bash templates/tests/nixos/test-screenshot-folder-consistency/check-nixos-screenshot-folder-consistency.sh
```

Or from inside the directory:

```bash
bash check-nixos-screenshot-folder-consistency.sh
```

Eval only; the five variants are evaluated in parallel, under 10 s warm on a 32-thread desktop.

## How it works

`01-scenario-screenshot-folder-consistency.nix` takes `VARIANT` from the env and builds one system:

- `nixos-desktop` and `nixos-laptop`: the real hosts, for their own declared data (`constants.screenshots` and any per-host override).
- `fixture-all`: a from-scratch host (`templates/tests/lib/fixture-host.nix`) with hyprland, mango, driftwm, niri, gnome, kde and cosmic.
- `fixture-caelestia` and `fixture-noctalia`: a from-scratch host with hyprland, driftwm and that one shell.

Coverage of every DE/WM/shell comes from the fixtures, so it does not depend on what the real hosts enable.

From the evaluated config it extracts every screenshot destination that is enabled in that variant: the HM activation `mkdir`, `home.sessionVariables.XDG_SCREENSHOTS_DIR` (mango/cosmic), the hyprland `hyprland.lua` env entry, the caelestia `shellExecOnce` command (read together with `execOnce`), mango `autostart_sh` (`mkdir -p`) and the `mango-screenshot` script, driftwm `settings.env.XDG_SCREENSHOTS_DIR` and the `driftwm-screenshot` script, niri `environment` and `screenshot-path`, the GNOME native screenshot UI destination (gnome-shell has no setting for it and always saves to `<xdg-user-dir PICTURES>/Screenshots`, so it is read from `xdg.userDirs.pictures`), and KDE `spectaclerc` `ImageSave.imageSaveLocation`. The mango script body is read from its derivation (`.drv`), not built; the read keeps the `.drv` string context (`appendContext ... path = true`) so it waits for the derivation write on Determinate Nix and works on an empty store. Each source is tagged with whether its context expands `$HOME` (shell scripts, session variables: yes; hyprland env, niri settings, KDE config: no). `$HOME` is then normalised to the evaluated home directory, `file://` and a trailing `/` are stripped, and the expected value is the shared constant `myconfig.constants.screenshots`, normalised the same way. noctalia has no screenshot configuration of its own, so its variant only guards that nothing diverges through the generic sources.

`check-nixos-screenshot-folder-consistency.sh` runs the variants in parallel, prints a per-check PASS/FAIL list, and additionally asserts the resolved destination is the identical string across the real hosts and across the fixtures. Exit 1 on any failure.

## Checks

Per variant:

| Check | Expected |
|-------|----------|
| Fixture enables its DEs/shells and every driftwm source is extracted (fixtures only) | all listed DEs/shells enabled; both `driftwm env XDG_SCREENSHOTS_DIR` and `driftwm-screenshot script` extracted |
| Every enabled screenshot-capable DE/WM has an extracted destination | none missing (guards against the extraction silently finding nothing) |
| All destinations identical after `$HOME` normalisation | at most one distinct value |
| Destinations equal the shared constant | equal to the normalised `myconfig.constants.screenshots` |
| No literal `$HOME` where it is not expanded | none in hyprland env, niri settings, KDE config |
| `[<source>] equals shared destination` (one per extracted source) | equal to the normalised constant |

Across variants:

| Check | Expected |
|-------|----------|
| Shared destination identical across the real hosts | exact same string |
| Shared destination identical across the fixture hosts | exact same string |

Limitation: cosmic shares `home.sessionVariables.XDG_SCREENSHOTS_DIR` with mango, so its coverage is only that variable.
