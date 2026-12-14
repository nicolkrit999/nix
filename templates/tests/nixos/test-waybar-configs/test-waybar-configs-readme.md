# test-waybar-configs

Verifies the generated waybar configs of `waybar-hyprland`, `waybar-mango` and `waybar-niri`: JSON validity, module wiring, shell syntax of every `exec` / `on-click`, per-monitor bar split on Mango and systemd unit binding.

## Run

Via the suite runner (from the repo root): `bash templates/tests/run-tests.sh --only nixos-waybar-configs` (name as shown by `--list`); the direct command is below.

```bash
bash templates/tests/nixos/test-waybar-configs/check-nixos-waybar-configs.sh
```

Or from inside the directory:

```bash
bash check-nixos-waybar-configs.sh
```

Runs in the `nixos-b` CI group (`test.conf`); 63 s inside the full parallel suite run of 2026-10-11. Needs `jq` and `bash`, supplied through `nix shell` by the script itself.

## How it works

`01-scenario-waybar-configs.nix` evaluates four from-scratch fixture hosts (`template-host-minimal` plus modules; independent of what the real hosts enable): `fixture-full` (hyprland, niri and mango on with two mango monitors, swaync, coffee, airplane), `fixture-bare` (same without those three widget services), `fixture-no-mango` (mango off) and `fixture-mango-no-monitors` (`mango.monitors = []`). For each variant it reads the generated `xdg.configFile."waybar-<wm>/config"` / `style.css` from home-manager, parses the config with `builtins.fromJSON`, and exposes per-check results as strings (`"ok"` / `"FAIL: ..."`). Expected values come from independent sources (host options such as `keyboardName`, `waybarLayout`, `mango.monitors`, the home-manager stylix palette), not from the module code.

`check-nixos-waybar-configs.sh` runs `nix eval --json --impure` for the results, the scenario controls, the raw config texts and the extracted shell snippets. It then parses each config with `jq` and runs `bash -n` on every `exec` / `on-click*` string, printing a per-check PASS/FAIL list and exiting non-zero on any failure. The mango-less fixture asserts that no Mango waybar config is generated.

## Checks

### Per window manager (each fixture variant with that WM)
| Check | Expected |
|-------|----------|
| config is non-empty JSON | at least one bar with `layer` and `modules-right` |
| every listed module is defined | each name in `modules-left/center/right` is a key of the bar |
| custom/notification iff swaync enabled | presence matches `myconfig.services.swaync.enable` |
| custom/coffee iff coffee enabled, right after custom/mic | presence matches `myconfig.services.coffee.enable`; the module directly follows `custom/mic` in `modules-right` |
| custom/coffee refreshes on signal 8 | `signal == 8` (the scripts send `RTMIN+8`), `return-type == "json"`, exec tests `coffee.service` |
| custom/coffee left-click runs the installed coffee-toggle by store path, no right-click | `on-click` == `${myconfig.services.coffee.togglePackage}/bin/coffee-toggle` (works without the coffee bins on waybar's `PATH`), that package is in HM `home.packages`, no `on-click-right` / `on-click-middle` |
| custom/coffee is always shown and re-polls every <= 10 s | every `exec` line printing `"class":"off"` prints `"text":"%s"` with a `<span color='#rrggbb'>glyph</span>` argument (never the old empty, hidden pill); `0 < interval <= 10` |
| custom/airplane iff airplane enabled, right after battery | presence matches `myconfig.services.airplane.enable`; the module directly follows `battery` in `modules-right` |
| custom/airplane signal equals the script's RTMIN signal and is unique on the bar | `signal` == the `AIRPLANE_SIGNAL=` value parsed from `airplane.sh`, differs from every other module's `signal`, `return-type == "json"`, `interval > 0` |
| custom/airplane exec/left/right click run the installed airplane by store path (status/toggle/pick) | `exec` / `on-click` / `on-click-right` == `${myconfig.services.airplane.package}/bin/airplane status` / `toggle` / `pick`; that package is in HM `home.packages` |
| custom/airplane format-icons cover exactly the alt values the script prints | `format-icons` keys == the `echo online`, `echo wifi-off`, `echo airplane` mode names in `airplane.sh` |
| style.css pill list styles #custom-airplane | the generated `style.css` contains `#custom-airplane` |
| style.css has 16 palette defines | 16 `@define-color base0X #rrggbb;` lines equal to the home-manager stylix palette |
| style.css has rules beyond the defines | file is not just the defines |
| ExecStart points at the generated config and css | `-c %h/.config/waybar-<wm>/config -s .../style.css` |

### Hyprland
| Check | Expected |
|-------|----------|
| single bar | exactly one bar |
| language on-click uses hyprctl switchxkblayout | present |
| switchxkblayout targets the configured keyboard | `keyboardName` if set, else `all` |
| no legacy hyprctl dispatch in config | absent |
| waybarLayout override wins | every `waybarLayout` key lands in `hyprland/language` |
| waybarWorkspaceIcons reach format-icons | all icons present plus `default` |
| unit bound to hyprland-session.target | `WantedBy` and `PartOf` |

### Mango (variants with mango on; the mango-less variant must not generate it)
| Check | Expected |
|-------|----------|
| bar count equals monitor count (>=1) | one bar per monitor, one fallback bar with none |
| every monitor string parses to a name | all strings start with `name:` and yield a clean name |
| bar outputs equal monitor names, in order | `output` list equals names parsed independently |
| bar outputs are distinct | no duplicates |
| no monitors gives one bar without output | fallback bar has no `output` |
| per-monitor modules use their own monitor name | tags/layout/window `exec` carry `--arg mon "<output>"` |
| fallback bar resolves the focused monitor at runtime | focused-monitor jq lookup in `custom/tags` |
| custom/layout case covers every layout symbol | S T M G K CT VT VS VG VK RT DW F VF |
| unit bound to mango-session.target | `WantedBy` and `PartOf` |

### Niri
| Check | Expected |
|-------|----------|
| single bar | exactly one bar |
| language on-click switches layout via niri msg | `niri msg action switch-layout-next` |
| workspaces on-click is activate | `activate` |
| waybarLayout override wins | every key lands in `niri/language` |
| unit bound to niri.service | `WantedBy`, `PartOf`, `After` |

### Cross-WM drift (variants with mango on)
| Check | Expected |
|-------|----------|
| weather, wifi, bluetooth, mic, coffee, airplane, notification, pulseaudio, battery, clock identical | niri and mango copies equal the hyprland copy |

### custom/coffee exec output
Every generated `custom/coffee.exec` is run with its `systemctl` store path swapped for a stub (`is-active` exits 0, then 3).

| Check | Expected |
|-------|----------|
| coffee on | JSON with `class` `active`, `text` exactly one `<span color='#rrggbb'>` around the cup (U+F0176), non-empty `tooltip` |
| coffee off | JSON with `class` `off`, `text` the struck cup (U+F0FAA) in a colour span, non-empty `tooltip` (the pill stays visible) |
| corpus | at least 3 coffee exec snippets |
| control | the off check rejects the old `{"text":"","class":"off"}` |

### Syntax and controls
| Check | Expected |
|-------|----------|
| jq parses each generated config | valid object or array; the corpus has at least 5 config files |
| all snippets pass bash -n | every `exec` / `on-click*` string of every bar (at least 50 collected) |
| controls | monitor-name parser, `afterBattery` / `after` helpers, airplane signal and mode parsers, some variant renders the airplane pill (so the airplane checks are not vacuous), undefined-module detector, snippet collector, no-monitors variant effective, `waybarLayout` non-empty on the fixture, jq rejects truncated JSON, bash -n rejects an unterminated `if`, the always-shown detector rejects an empty off text and accepts an off line with a glyph span |
