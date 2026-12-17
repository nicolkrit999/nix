# test-flatpak-appimages-contributors

Eval-only guard for the generic `programs.flatpak` and `programs.appimages` modules (`modules/nixos/programs/{flatpak,appimages}.nix`) and the way contributors feed them through `myconfig.ifEnabled.programs.<name>`: each contributor (`krit.services.flatpak-common`, `krit.services.desktop.flatpak`, `krit.services.laptop.flatpak`, `krit.services.appimages-common`) must switch its generic module on, the lists of several contributors must merge without duplicates, and the values must reach `services.flatpak` / `environment.systemPackages`. It does not test which packages a real host chooses.

## Run

Via the suite runner (from the repo root): `bash templates/tests/run-tests.sh --only nixos-flatpak-appimages-contributors`.

From the repo root:

```bash
bash templates/tests/nixos/test-flatpak-appimages-contributors/check-nixos-flatpak-appimages-contributors.sh
```

From inside the directory:

```bash
bash check-nixos-flatpak-appimages-contributors.sh
```

Runtime: about 25 s local warm (one eval of nine fixture twins, no build), CI group `heavy-a` with cap 3 (`test.conf`).

## How it works

`01-scenario-flatpak-appimages-contributors.nix` builds fresh `template-host-minimal` fixtures (`lib/fixture-host.nix`; the real module tree, nothing enabled) and turns on only the contributor modules under test: none, desktop alone, laptop alone, common alone, desktop + common, all three, plus `appimages-common` alone. Results are read from `config.services.flatpak`, `config.myconfig.programs.*` and `config.environment.systemPackages`. Package lists are compared by app id, and against the contributors' own option values instead of hardcoded lists (no host choice is asserted). Nothing is built.

Controls (each can fail):

- a twin that sets `programs.flatpak.packages` / `programs.appimages.apps` without any contributor must leave the service off and install nothing (the `enable` flag is the gate);
- a twin repeating a package id of common from a second definition must be reported by the duplicate filter;
- the common twin must differ from the none twin in `remotes` (so "passed through" cannot be satisfied by the nix-flatpak default), while the desktop-only twin must equal the default (a module that always passes `remotes = []` is caught);
- the laptop contributor must define packages (otherwise its pass-through check is vacuous).

Mutant check done by hand: making `flatpak.nix` always pass `remotes` fails `check-remotes-untouched-when-empty`.

## Checks

| Check | Expected |
|-------|----------|
| `check-no-contributor-flatpak-off` | no contributor: `programs.flatpak.enable` and `services.flatpak.enable` false, no packages |
| `check-contributor-enable-flag-is-the-gate` | packages set but no contributor enabled: `services.flatpak.enable` false, no packages installed |
| `check-host-only-enables-flatpak` | desktop module alone enables `programs.flatpak` and `services.flatpak`, packages equal the option values |
| `check-host-packages-reach-services-flatpak` | laptop module alone defines a non-empty list, enables the service, packages equal the option values |
| `check-common-only-enables-flatpak` | common alone enables the service, installs a non-empty list equal to the option values |
| `check-both-merge-without-duplicates` | desktop + common (and all three): service on, merged list is the union of the contributors, no repeated app id |
| `check-control-duplicate-is-detected` | a repeated id from a second definition is flagged by the duplicate filter |
| `check-update-auto-passed-through` | `update.auto.{enable,onCalendar}` equal the option values; on with common, off without it |
| `check-remotes-passed-through-when-set` | `flathub` among the remotes, remote names equal the option, and differ from the nix-flatpak default |
| `check-remotes-untouched-when-empty` | desktop alone (empty `remotes`): `services.flatpak.remotes` equals the untouched default, which is non-empty |
| `check-overrides-passed-through` | devtoolbox override `Context.filesystems = [ "home" ]` present, override app ids equal the option's, none without common |
| `check-appimages-common-enables-appimages` | none: appimages off, no apps; `appimages-common`: enabled, non-empty apps, each pname in `systemPackages` |
| `check-appimages-options-without-enable-install-nothing` | apps defined but module disabled: none of them in `systemPackages` |
| `check-appimages-and-flatpak-independent` | `appimages-common` leaves flatpak off, `flatpak-common` leaves appimages off |
