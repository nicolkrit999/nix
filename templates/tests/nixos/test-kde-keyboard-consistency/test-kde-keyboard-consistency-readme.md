# test-kde-keyboard-consistency

Guards that the Plasma keyboard settings (`modules/nixos/programs/de-wm/kde/kde-inputs.nix`, rendered by plasma-manager into `~/.config/kxkbrc`) carry the same layout, variant and options as the constants every other session uses (`constants.keyboardLayout`, `keyboardVariant`, `keyboardOptions`; Hyprland, Niri and Mango read them directly, the system console/X11 layer reads layout and variant through `services.xserver.xkb`). A Plasma session that silently drops a layout or variant switches layouts differently from the rest. An absent `Options` key passes the per-host check (empty `keyboardOptions`); a set one must equal `constants.keyboardOptions`.

## Run

Via the suite runner (from the repo root): `bash templates/tests/run-tests.sh --only nixos-kde-keyboard-consistency` (name as shown by `--list`).

From repo root:

```bash
bash templates/tests/nixos/test-kde-keyboard-consistency/check-nixos-kde-keyboard-consistency.sh
```

From inside the directory:

```bash
bash check-nixos-kde-keyboard-consistency.sh
```

Eval only, no builds. `nixos-b` CI group, 5 minute cap (`test.conf`).

## How it works

`01-scenario-kde-keyboard-consistency.nix` builds minimal fixture hosts (`lib/fixture-host.nix`, `template-host-minimal` with only `programs.kde.enable` forced on) and reads the rendered `home-manager.users.<user>.programs.plasma.configFile.kxkbrc.Layout` values. Expected values are the constants of that same host, parsed at test time. A missing key counts as a mismatch. No real host is read.

`report` runs the five checks on a multi-layout fixture (four layouts, variants and an XKB option) and additionally requires `Options` to be set, so the unset-tolerant check cannot pass there only because the key is absent. `control` runs the same five checks on a defaults fixture, checks `kxkbrc` follows other constants, and feeds both comparators (strict for layout/variant, unset-tolerant for options) planted mismatching and unset values.

## Checks

| Check | Expected |
|-------|----------|
| `fixture (multi-layout): kxkbrc LayoutList == constants.keyboardLayout` | equal strings |
| `fixture (multi-layout): kxkbrc VariantList == constants.keyboardVariant` | equal strings |
| `fixture (multi-layout): kxkbrc Options unset or == constants.keyboardOptions` | unset or equal strings |
| `fixture (multi-layout): kxkbrc LayoutList == services.xserver.xkb.layout` | Plasma and the system layer agree |
| `fixture (multi-layout): kxkbrc VariantList == services.xserver.xkb.variant` | Plasma and the system layer agree |
| fixture (multi-layout): kxkbrc Options is set | equals the fixture's `keyboardOptions` |
| fixture (module defaults): the five `kxkbrc` checks above | same equalities on a minimal KDE fixture (fails if the fixture lost KDE) |
| control: LayoutList follows constants.keyboardLayout | fixture with `keyboardLayout = "us,de"`: `LayoutList` is `us,de` |
| control: VariantList follows constants.keyboardVariant | fixture with another variant: `VariantList` follows |
| control: comparator rejects a mismatch | planted differing strings are not `ok` |
| control: unset-tolerant comparator still rejects a mismatch | planted differing `Options` strings are not `ok` |
| control: unset-tolerant comparator accepts an unset value | planted `null` `Options` is `ok` |
| control: comparator rejects an unset value | planted `null` is not `ok` |
