# test-snapshots-contract

Contract between the snapper configs declared by `services.snapshots` and the `snap-*` helper scripts (`snapshot-functions.nix`) that address them by name. Eval only, no builds.

## Run

Via the suite runner (from the repo root): `bash templates/tests/run-tests.sh --only nixos-snapshots-contract` (name as shown by `--list`); the direct command is below.

From repo root:

```bash
bash templates/tests/nixos/test-snapshots-contract/check-nixos-snapshots-contract.sh
```

From inside the directory:

```bash
bash check-nixos-snapshots-contract.sh
```

`FLAKE_ROOT=<path>` evaluates another copy of the repo. The two fixtures evaluate in parallel; under a minute.

## How it works

`01-scenario-snapshots-contract.nix` builds a fixture on `template-host-minimal` (`services.snapshots` and impermanence on; the `HOST` env var picks `data-disk`, which also enables `krit.services.data-disk` with a placeholder uuid, or `no-data-disk`) and runs the same checks twice: on that config and on an `extendModules` variant with `myconfig.services.impermanence.enable = mkForce false`. The variant is the control: with the root config named `root` the script-literal check must pass, proving the check can only fail on a real name mismatch. `report` is one `label<TAB>result` line per check (`ok` or `FAIL: <detail>`). No real host is read.

The root-side config is selected by its expected name (`persist` or `root`). The properties of the data-disk configs themselves are covered by `test-data-disk`.

Script text is read from the `text` attribute of the HM `home.packages` derivations (no build). Literals `snapper -c <lit>`, `CFG="<lit>"` and `_snap-create <lit>` are extracted by regex and compared with the keys of `services.snapper.configs`. The `scripts` attribute exports the script texts as JSON; the shell writes them out and runs `bash -n` on each.

## Checks

Per fixture, for both the base config and the impermanence-off variant:

| Check | Expected |
|-------|----------|
| config keys | exactly `home` and `persist` (base) or `home` and `root` (variant), plus `files`, `games` and `heroic-prefixes` only where `myconfig.krit.services.data-disk.enable` is true |
| root-side SUBVOLUME | base: `/persist`; variant: `/` |
| ALLOW_USERS | `[ myconfig.constants.user ]` on `home` only; the root-side (`persist`/`root`) config has the default empty `ALLOW_USERS` |
| activation script | named `createSnapperDirs`; `createSnapperHome` no longer defined |
| TIMELINE_LIMIT_* | all five limits on every config are numeric strings |
| activation text | contains `btrfs subvolume create <dir>/.snapshots` (`/persist/.snapshots` or `/.snapshots`) |
| helper scripts installed | HM packages contain `snap-lock`, `snap-unlock`, `snap-create-home`, `snap-create-root` |
| script literals | every config name literal in those scripts is a key of `services.snapper.configs` |
| scripts have text | each script derivation exposes non-empty text |

Per fixture, once:

| Check | Expected |
|-------|----------|
| btrfs assertion passes | base: no failing `services.snapshots` assertion on the fixture config |
| btrfs assertion fires | with `fileSystems."/home".fsType` forced to `ext4` (`extendModules`) exactly one `services.snapshots` assertion fails |

Per fixture, base scripts only:

| Check | Expected |
|-------|----------|
| `bash -n` | `snap-lock`, `snap-unlock`, `snap-create-home`, `snap-create-root` parse |

## History

Before the `snapper` persist-name fix, `snap-lock`, `snap-unlock` and `snap-create-root` hard-coded `root` while the impermanence config is named `persist`, so the "script literals" check failed on the base config of both real hosts (the variant passed). `snapshot-functions.nix` now builds the scripts with `mkScripts rootConfigName`, so the literals follow the real config name and the check passes on both configs.
