# test-monitor-layout-consistency

Asserts that the monitor layout declared four times (hyprland, mango, niri, driftwm) agrees on the real `nixos-desktop` and `nixos-laptop` hosts, and that the laptop `home` specialisation is self-consistent, turns eDP-1 off and mirrors the desktop's monitor settings (it duplicates them literally, so they can drift).

## Run

Via the suite runner (from the repo root): `bash templates/tests/run-tests.sh --only nixos-monitor-layout-consistency` (name as shown by `--list`); the direct command is below.

From repo root:

```bash
bash templates/tests/nixos/test-monitor-layout-consistency/check-nixos-monitor-layout-consistency.sh
```

From inside the directory:

```bash
bash check-nixos-monitor-layout-consistency.sh
```

`FLAKE_ROOT=<path>` evaluates another copy of the repo (default: the tree containing the script).

## How it works

`01-scenario-monitor-layout-consistency.nix` loads the real flake and normalises the four sources into one shape (width, height, rounded refresh, scale, position, rotation in degrees, off): `myconfig.programs.hyprland.monitors` (mode/position strings, `mirror` counts as off), `myconfig.programs.mango.monitors` (`monitor_rule` strings parsed, `disable:1` is off, `rr` is rotation) `myconfig.programs.niri.outputs` and `myconfig.programs.driftwm.outputs` (`mode` string, `position` list, `transform` as degrees, names in `disabledOutputs` are off). A shared comparison function reports per-field mismatches. Mode (width, height, refresh), scale and position are skipped for disabled or mirrored outputs and when fewer than two outputs are active. A field unset in one source counts as a mismatch. Control checks run the same function on a niri copy with mutated values and require it to flag them. Each `check-*` attribute is `"ok"` or `"FAIL: <detail>"`; the script runs `nix eval --raw --impure` per attribute. Eval only, no builds. The layout comparisons and the driftwm output references are about the real hosts' own declared data (read whether or not the compositor is enabled); the two driftwm controls run on a literal synthetic config, so they do not depend on what a host declares. Host-choice pins (concrete rotation/mode values, which outputs are enabled, which WMs are on, waybar icons) are deliberately not asserted; only cross-source agreement and the specialisation's eDP-1 and lid contract. For the mirror comparison the specialisation's monitor names are translated to desktop connectors: a `desc:` name by the serial the desktop's `gnome.monitors` declares, a KDE/driftwm alias by the `desc:` name it is a prefix of (`asus`, `lg`). No serial is written in the test. Apart from the driftwm controls, the test uses the real hosts. niri off-state is read from `enable` (`!(o.enable or true)`).

## Checks

### desktop
| Check | Expected |
|-------|----------|
| presence | DP-1, DP-2, HDMI-A-1 in hyprland, mango, niri and driftwm |
| width / height / refresh / scale | equal across the three |
| rotation | equal across the three |
| position | equal for enabled outputs |
| HDMI-A-1 | mirrored/disabled in all four (driftwm: `disabledOutputs`; niri: `enable = false`; hyprland: mirror or `disabled`; mango: `disable:1`) |
| driftwm output references (both hosts) | every `disabledOutputs` name is a declared output, every `startupCameras` output is declared and enabled (nothing to check on a host that declares none) |
| control: driftwm output references (synthetic) | a clean config passes; an unknown disabled output and a camera on a disabled output are both flagged |
| control: driftwm rotation (synthetic) | `transform = "90"` is read as 90 degrees and matches itself; without it the comparison flags a mismatch |

### laptop base
| Check | Expected |
|-------|----------|
| presence, mode, rotation | eDP-1 in all four and equal |
| scale | equal |
| position | equal (skipped: single active output) |

### laptop specialisation home
| Check | Expected |
|-------|----------|
| desc: monitors | each has a niri output keyed `make model serial` |
| mode / scale / rotation / position | hyprland equals niri per output |
| niri outputs | none without a hyprland monitor |
| monitorWorkspaces, wallpapers targetMonitor | refer to declared outputs (wallpapers also allow the `*` catch-all) |
| eDP-1 | disabled in hyprland, niri, kde and driftwm |
| mirror of `nixos-desktop` | hyprland, niri, kde and driftwm entries of the two external monitors, `monitorWorkspaces` equal the desktop's; the eDP-1 wallpaper equals the laptop base's (the other wallpapers are the specialisation's own and not compared) |
| `HandleLidSwitch*` | all `ignore` |

### controls
| Check | Expected |
|-------|----------|
| mutated scale / refresh / position / rotation | flagged |
| disabled HDMI-A-1 | not part of the position comparison |
| undeclared wallpaper target (synthetic) | flagged |
| eDP-1 check run on the laptop base (eDP-1 on) | flagged in all four |
| one drifted value in each mirrored setting and in the eDP-1 wallpaper | each comparison flags it |
