# test-waybar-configs

Verifies the generated waybar configs of `waybar-hyprland`, `waybar-mango`, `waybar-niri` and `waybar-driftwm`: JSON validity, module wiring, shell syntax of every `exec` / `on-click`, per-monitor bar split on Mango and systemd unit binding. Also covers the control center: the `custom/control-center` module, the generated panel config of each compositor, the logic of `control-center.py` behind the bar icon, and the `custom/performance` module with `performance.py`. Also covers the calendar popup on the clock: the `clock` module, `calendar.json` / `calendar.css` of each compositor and the logic of `calendar-popup.py`. Also covers the one-panel rule: the bar has at most one popup or separate window open among those it opened (`waybar-panel`, `panel.sh`), every click on every bar goes through it, and the notification shortcut does too.

## Run

Via the suite runner (from the repo root): `bash templates/tests/run-tests.sh --only nixos-waybar-configs` (name as shown by `--list`); the direct command is below.

```bash
bash templates/tests/nixos/test-waybar-configs/check-nixos-waybar-configs.sh
bash templates/tests/nixos/test-waybar-configs/check-nixos-waybar-control-center.sh
bash templates/tests/nixos/test-waybar-configs/check-nixos-waybar-performance.sh
bash templates/tests/nixos/test-waybar-configs/check-nixos-waybar-calendar.sh
bash templates/tests/nixos/test-waybar-configs/check-nixos-waybar-panel.sh
```

Or from inside the directory:

```bash
bash check-nixos-waybar-configs.sh
bash check-nixos-waybar-control-center.sh
bash check-nixos-waybar-performance.sh
bash check-nixos-waybar-calendar.sh
bash check-nixos-waybar-panel.sh
```

Runs in the `nixos-b` CI group with a 15 min cap (`test.conf`). Local warm runs of 2026-12-27: about 60 s for the configs script, about 2 s for the control center one; the performance script takes a few seconds (not timed separately), the calendar one about 2 s, the panel one about 1 minute with the race cases. Warm run of the whole folder on 2026-12-31: about 160 s (configs script about 80 s, panel script about 60 s); a cold one takes a few minutes. Needs `jq`, `bash` and `python3`, supplied through `nix shell` by the scripts themselves. Nothing opens a window, no power command is ever run, and the panel script never reaches the session bus, swaync, vicinae or a process it did not start.

## How it works

`01-scenario-waybar-configs.nix` evaluates from-scratch fixture hosts (`template-host-minimal` plus modules; independent of what the real hosts enable; the four variants below enable all four waybars explicitly, since the template host turns some off): `fixture-full` (hyprland, niri, mango and driftwm on with two mango monitors, swaync, coffee, airplane, bluetooth, a hyprland `keyboardName`), `fixture-bare` (swaync, coffee, airplane and bluetooth forced off, empty `keyboardName`, another hostname), `fixture-no-mango` (mango off) and `fixture-mango-no-monitors` (`mango.monitors = []`, bluetooth off with swaync on, so the two gates are told apart). A fifth, `fixture-kde-only`, enables KDE with all four window managers off and all four waybars on, to check the "bar enabled, window manager off" warnings. For each of the four variants it reads the generated `xdg.configFile."waybar-<wm>/{config,style.css,control-center.json,control-center.css,calendar.json,calendar.css}"` from home-manager and exposes per-check results as strings (`"ok"` / `"FAIL: ..."`). Expected values come from independent sources (host options, the home-manager stylix palette, `airplane.sh`, the state names and color slots parsed out of `control-center.py`), not from the Nix module code.

`check-nixos-waybar-configs.sh` runs `nix eval --json --impure` for the results, the scenario controls, the raw config texts and the extracted shell snippets. It then parses each JSON file with `jq`, runs `bash -n` on every bar `exec` / `on-click*` and panel command, and runs the panel's keyboard and mic commands against stubbed `hyprctl` / `niri` / `mmsg` / `wpctl`. The package checks (`packages` attribute) evaluate twelve more hosts. The mango-less fixture asserts that no Mango waybar config is generated.

`bar_exec_checks.py` runs the generated `custom/notification` and `custom/wifi` `exec` scripts and the panel's `bluetoothToggle` with `nmcli`, `swaync-client`, `bluetoothctl`, `rfkill` and `sleep` stubbed on `PATH`; a command that still names another store path is not run. No real network, notification daemon or adapter is touched.

`check-nixos-waybar-control-center.sh` runs `control_center_checks.py` on `modules/nixos/programs/waybar/control-center.py` (`CC_SRC` overrides the path). `status` runs as a subprocess with `gi` blocked (so it needs no GTK and no display), a fake sysfs in `CC_POWER_SUPPLY_DIR` and a fake airplane binary; `health`, `battery`, `time_left`, `time_to_full`, `battery_tip`, `airplane_status`, `mic_tip`, `bluetooth_tip`, `bar_state`, `layout_label`, `smooth_outline` and `parallel_outline` are called directly. For the `CC_GEOMETRY_DUMP` / `CC_RENDER` hooks and the panel's behaviour, `panel()` runs on a stubbed `gi` (a `MagicMock`, GTK is never imported) and its `place` / `dump` / `do_activate` / `build` / `show_bluetooth` methods are called by hand with `subprocess.Popen` patched: no window exists, no command is started and `toggle` is never run.

`check-nixos-waybar-performance.sh` runs `performance_checks.py` on `modules/nixos/programs/waybar/performance.py` (`PERF_SRC` overrides the path). It also loads `modules/nixos/services/sensor-panel/sensor-panel.py` (`PANEL_SRC`, with PIL and pywayland stubbed) and checks that both give the same temperature rounding, CPU usage, sampling window and warning levels. Each case builds a fake `/proc` and `/sys` (`PERF_ROOT`; `cardN/device` is a symlink, as in sysfs) and runs the script with a `PATH` that holds nothing or only a fake `nvidia-smi`, so the machine's hardware is never read. A small harness replaces `time.sleep` / `time.monotonic` (the sample is instant, and the fake counters change "during" it), answers `os.statvfs` for `PERF_DISK` only and logs which files are read. Two last cases run the script unpatched.

`check-nixos-waybar-calendar.sh` runs `calendar_popup_checks.py` on `modules/nixos/programs/waybar/calendar-popup.py` (`CAL_SRC` overrides the path; a `control-center.py` must sit next to it). The module is imported with `gi` blocked for the date logic. `panel()` then runs on a small fake widget tree in place of GTK, so the buttons, tabs, arrows, scroll, keys and clicks are driven through the handlers the popup connects. The day is frozen, `locale` is a fake script, `subprocess.Popen` is patched: no window exists and nothing is started. The popup has no compositor layer rule, so there is none to check.

`check-nixos-waybar-panel.sh` runs `panel_checks.py`, which executes `modules/nixos/programs/waybar/panel.sh` (`PANEL_SH` overrides the path) with `bash -euo pipefail`, the options `writeShellApplication` sets. The built `waybar-panel` is not used: its own `PATH` would put the real `busctl` ahead of the stub. `PATH` holds only the stubs (`busctl`, `swaync-client`, `vicinae`, a fake window and terminal) and a few symlinked tools, `XDG_RUNTIME_DIR` is a fresh folder per case. Windows are throwaway `sleep` processes noted by the script's own `run`; the airplane list is the real `airplane.sh pick` on the stubbed `vicinae`. Stub popups stay resident like the real ones. Race cases hold a launcher or popup back until the case creates a `go` file, so their order does not depend on timing; a `cat` wrapper can slow the reading of `/proc/<pid>/stat`, and the `swaync-client` stub can be slowed to make two clicks overlap. Bus names and the close action name are parsed from the two popup scripts.

## Checks

### Per window manager (each fixture variant with that WM)
| Check | Expected |
|-------|----------|
| config is non-empty JSON | at least one bar with `layer` and `modules-right` |
| every listed module is defined | each name in `modules-left/center/right` is a key of the bar |
| custom/notification iff swaync enabled | presence matches `myconfig.services.swaync.enable` |
| modules-right is shelf, pulseaudio, wifi, coffee?, performance, control-center, notification? | every bar lists exactly `cffi/shelf`, `pulseaudio`, `custom/wifi`, `custom/coffee` (iff coffee), `custom/performance`, `custom/control-center`, `custom/notification` (iff swaync), in that order |
| pulseaudio tooltip and click | `tooltip-format` has `{desc}` and `{volume}%` and ends with the `Click to open the volume mixer`, `Right click to mute or unmute` and `Scroll to change the volume by 5%` lines; `on-click` runs `pavucontrol` |
| pulseaudio right click and scroll | `on-click-right` is `waybar-panel close; <store wpctl> set-mute @DEFAULT_AUDIO_SINK@ toggle` (compared as text, never run); `scroll-step` is 5 |
| custom/performance is a polled json module | `return-type` `json`, `format` `{icon}`, `0 < interval <= 10` |
| custom/performance format-icons cover exactly the levels performance.py returns | keys == the levels parsed from `level()` |
| custom/performance icons differ per level | two distinct strings (default, red) |
| custom/performance runs the packaged performance.py with this waybar's cpuHotTemp | store-path `python3` on the store copy of `performance.py`, then `--cpu-hot <programs.waybar-<wm>.cpuHotTemp>` |
| with the sensor panel every waybar passes the panel's limit and sensors, not cpuHotTemp | `--cpu-limit`, `--cpu-sensor`, `--gpu-pci` from `services.sensor-panel`, no `--cpu-hot` |
| configured disks reach every waybar, none by default | `--disks=<JSON>` from `programs.waybar-performance.disks` |
| every waybar passes the tooltip colours | `--color-ok`, `-warn`, `-hot`, `-busy`, `-bg` in the exec |
| custom/performance click toggles btop in the configured terminal | `waybar-panel toggle performance <constants.terminal.name> -e waybar-panel run performance <store>/bin/btop` |
| custom/coffee defined iff coffee enabled | presence matches `myconfig.services.coffee.enable` |
| custom/coffee refreshes on signal 8 | `signal == 8` (the scripts send `RTMIN+8`), `return-type == "json"`, exec tests `coffee.service` |
| custom/coffee left-click closes panels, then runs the installed coffee-toggle, no right-click | `on-click` == `waybar-panel close; ${myconfig.services.coffee.togglePackage}/bin/coffee-toggle`, that package is in HM `home.packages`, no `on-click-right` / `on-click-middle` |
| custom/coffee is always shown and re-polls every <= 10 s | every `exec` line printing `"class":"off"` prints `"text":"%s"` with a `<span color='#rrggbb'>glyph</span>` argument (never the old empty, hidden pill); `0 < interval <= 10` |
| control-center signal equals the airplane script's RTMIN signal and is unique | `signal` == the `AIRPLANE_SIGNAL=` value parsed from `airplane.sh`, differs from every other module's `signal` |
| control-center is a polled json module | `return-type == "json"`, `interval > 0` |
| control-center shows the icon then the status text, with no padding of its own and never hidden | `format == "{icon}{text}"`, every `format-icons` entry is one coloured span with nothing around it, `hide-empty-text` not set |
| control-center format-icons cover exactly the states bar_state returns | keys == the states returned by `bar_state` in `control-center.py` |
| control-center on-click toggles the control-center panel | `waybar-panel toggle control-center <waybar-control-center> toggle --config ... --style ...`; `exec` is the same binary with `status`, both on `waybar-<wm>/control-center.{json,css}` |
| control-center.json and control-center.css are generated | both files exist, the css styles `.panel` |
| control-center.css references only defined colors | every `@name` has a `@define-color` |
| control-center.json has every color the panel asks for | each `base0X` named in `control-center.py` is a key of `colors` |
| panel stays inside the bar's right margin | `right` >= bar `margin-right` |
| power commands are systemctl suspend, reboot, poweroff | each of `suspend` / `reboot` / `poweroff` is a store-path `systemctl <verb>` with no other argument |
| no other panel command touches power | no other string in the json mentions `systemctl`, `loginctl`, `shutdown`, `poweroff` or `reboot` |
| panel airplane bin is the installed airplane, null when disabled | `airplane` == `${myconfig.services.airplane.package}/bin/airplane` and installed, else `null` |
| panel bluetoothToggle is a command iff bluetooth enabled | else `null` |
| panel weather and weatherOpen query the configured location | both use `wttr.in/<constants.weather>` |
| panel layouts are the format-* entries of waybarLayout | this compositor's `waybarLayout` without non-`format-` keys, not empty |
| style.css styles #custom-control-center and its low / critical classes | the three selectors are present |
| style.css has 16 palette defines | 16 `@define-color base0X #rrggbb;` lines equal to the home-manager stylix palette |
| style.css has rules beyond the defines | file is not just the defines |
| ExecStart points at the generated config and css | `-c %h/.config/waybar-<wm>/config -s .../style.css` |

### Panel wiring (each fixture variant with that WM)
| Check | Expected |
|-------|----------|
| every click command of every bar is exactly the expected one through waybar-panel | every `on-click*`, `on-double-click*`, `on-triple-click*`, `menu*` and `actions` key of every module of every bar equals a per-compositor table, nothing more and nothing less, so a new click that bypasses `waybar-panel` fails. Table: volume, network, performance, control-center, calendar and notifications toggle their panel; coffee, sink mute, mango layout clicks close then act; notification right click closes all but notifications; clock left click and window title only close; niri workspaces `activate` (built-in) |
| waybar-panel is installed with the bar | in HM `home.packages` |
| control-center.json bluetoothOpen and airplaneMenu | `waybar-panel toggle bluetooth ... blueman-manager` iff bluetooth, `waybar-panel toggle airplane-menu ... airplane pick` iff airplane, else `null` |
| popups leave closing other panels to waybar-panel | no `closeNotifications` key in either popup json |
| both popups have the same top gap, measured from under the bar | equal `top` in both, above 0 and below the bar height |
| swaync runs the patched package (swaync on) | `services.swaync.package` has the exclusive-zone patch, and no other swaync is in `home.packages` |

### waybar-panel across files (`fixture-full`)
| Check | Expected |
|-------|----------|
| waybar-panel is panel.sh with errexit, nounset, pipefail | built text holds `panel.sh`, the three options and coreutils, procps, systemd, util-linux on `PATH` |
| panel names are exactly the ones panel.sh closes | names toggled by bar configs, control-center json and shortcuts == `panels=` in `panel.sh` |
| notifications shortcut runs waybar-panel (per WM) | Super+N of hyprland, niri, mango, driftwm is `waybar-panel toggle notifications` |

### Calendar popup wiring (each fixture variant with that WM, one row per compositor)
| Check | Expected |
|-------|----------|
| clock has no tooltip | `tooltip` false, no `tooltip-format`, no `calendar` block, on every bar |
| clock format, format-alt and locale unchanged, left click keeps waybar's toggle and only closes panels | the date and time formats after one colour span, `locale` = `constants.mainLocale`, no `format-alt-click`, `on-click` is `waybar-panel close` |
| right click toggles the calendar panel | `waybar-panel toggle calendar <waybar-calendar> toggle` with this bar's `calendar.json` and `calendar.css` |
| calendar.json and calendar.css are generated | both files exist, the css styles `.day.today` |
| calendar.css references only defined colors | every `@name` has a `@define-color`; `fg_today` is used and defined |
| bar locale and locale command | `locale` = `constants.mainLocale`, `localeCommand` is glibc's `bin/locale` |
| colors.panel and colors.line | palette `base00` / `base05`; covers every color `calendar-popup.py` asks for |
| a changed bar config drops both resident popups | `config` `onChange` has one calendar and one control-center `pkill` |
| changed calendar files drop the resident popup | `calendar.json` / `calendar.css` `onChange` is the calendar `pkill` alone |
| `waybar-calendar` wrapper | its derivation sets `CALENDAR_SURFACE` to `control-center.py` and `CC_LAYER_SHELL` (read with `nix derivation show`, nothing built) |

### Warnings for a bar whose window manager is off
| Check | Expected |
|-------|----------|
| only bars whose window manager is off warn (the four variants) | no `waybar-*` warning in home-manager `warnings` with the window manager on; only the `waybar-mango` one in the mango-less variant |
| fixture has KDE only and all four waybars enabled | KDE on; hyprland, niri, mango, driftwm off; four `waybar-<wm>.enable` on |
| exactly the four waybar warnings | `waybar-<wm> is enabled but <title> is not: ...`, one per bar and nothing else starting with `waybar-` |
| all four reach the system warnings | the same four in `config.warnings`, behind the home-manager user prefix |
| system toplevel still evaluates | `system.build.toplevel.drvPath` does not throw |
| no waybar user service | no `waybar*` unit |
| no waybar config file | no `waybar*` entry in `xdg.configFile` |

### Packages of each waybar enabled alone
For each of hyprland, niri, mango and driftwm: only that compositor is on, once with bluetooth and once with swaync. Each host has a twin with that `waybar-<wm>.enable = false`; a package counts only if `home.packages` holds it more often than in the twin.

| Check | Expected |
|-------|----------|
| fixture runs only this waybar, the off twin none | only that compositor and bar config; the twin generates none |
| the waybar installs everything it runs in home.packages | `waybar-panel`, `btop`, `networkmanager`, `networkmanagerapplet`, `pavucontrol`, `wireplumber`, `xdg-utils`; `blueman` and `bluez` with bluetooth; the patched swaync with swaync |
| the waybar installs nothing for a disabled feature | no `blueman` / `bluez` without bluetooth, no swaync without swaync |
| with the bar off swaync still installs waybar-panel (swaync hosts) | the twin has `waybar-panel` for the shortcut |
| only the patched swaync is in home.packages (swaync hosts) | no stock `swaynotificationcenter` |

### File shelf wiring (each fixture variant with that WM)

| Check | Expected |
|-------|----------|
| `cffi/shelf` first of modules-right, loads the plugin | on every bar, `module_path` is the store `libwaybar-shelf.so` |
| popup-command | `waybar-panel toggle shelf <waybar-shelf> toggle` with this bar's `shelf.json` and `shelf.css` |
| icon formats | `format-empty` is one colour span, `format` the same plus ` {}` |
| `shelf.json` | `colors` are palette `base00` / `base05`, `paste` is the store `wl-paste`, `top` equals the calendar's, `right` >= `margin-right` |
| `shelf.css` | only defined colors, `@fontPropo@` replaced |
| a changed bar config, `shelf.json` or `shelf.css` | `onChange` kills the resident shelf popup |

### Hyprland
| Check | Expected |
|-------|----------|
| single bar | exactly one bar |
| keyboardNext switches the configured keyboard, else all | `hyprctl switchxkblayout <keyboardName> next`, or `all` when empty |
| no legacy hyprctl dispatch in bar or panel config | absent |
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
| keyboardNext dispatches switch_keyboard_layout | `mmsg dispatch switch_keyboard_layout` |
| per-monitor modules use their own monitor name | tags/layout/window `exec` carry `--arg mon "<output>"` |
| fallback bar resolves the focused monitor at runtime | focused-monitor jq lookup in `custom/tags` |
| custom/layout case covers every layout symbol | S T M G K CT VT VS VG VK RT DW F VF |
| unit bound to mango-session.target | `WantedBy` and `PartOf` |

### Niri
| Check | Expected |
|-------|----------|
| single bar | exactly one bar |
| keyboardNext switches layout via niri msg | `niri msg action switch-layout-next` |
| workspaces on-click is activate | `activate` |
| unit bound to niri.service | `WantedBy`, `PartOf`, `After` |

### driftwm

| Check | Expected |
|-------|----------|
| single bar | one bar object |
| left and center | `custom/window` alone on the left (no workspaces module), `clock` in the center |
| keyboardNext | `driftwm msg action switch-layout next` |
| title module | polls `state` and `focus`, passes `$WAYBAR_OUTPUT_NAME`, falls back to user@host |
| unit bound to driftwm.service | `WantedBy`, `PartOf`, `After` |

### driftwm window title (stubbed `driftwm`, the generated jq filter)

The filter is built (a `writeText`) and the bar's real `exec` runs against canned `state` / `focus` replies.

| Check | Expected |
|-------|----------|
| focused window in view | its title, markup escaped, cut to 25 characters |
| unfocused window | user@host |
| view edges | shown just inside the edge of this monitor's view, user@host just outside, zoom counted |
| other monitor | does not show a window outside its own view |
| no output name | the active monitor is used |
| pinned window | shown only on its monitor and only while focused |
| driftwm not answering | user@host |
| control | the fallback names the fixture host and is not empty |

### Cross-WM drift (variants with mango on)
| Check | Expected |
|-------|----------|
| wifi, performance, coffee, notification, pulseaudio identical | niri, mango and driftwm copies equal the hyprland copy |
| clock differs only by the config path | equal once `waybar-<wm>/` is normalised |
| calendar.json and calendar.css identical | same content on all four |
| custom/control-center differs only by the config path | equal once `waybar-<wm>/` is normalised |
| `cffi/shelf`, `shelf.json`, `shelf.css` | equal on all four once `waybar-<wm>/` is normalised |
| control-center.json differs only in the keyboard keys | equal without `keyboardState`, `keyboardNext`, `layouts` |
| control-center.css identical | same text on all four |

### Panel keyboard and mic commands (stubbed)
| Check | Expected |
|-------|----------|
| hyprland keyboardState reads the named keyboard | the `keyboardName` device's layout |
| hyprland keyboardState without keyboardName reads the main keyboard | the `main` device's layout |
| niri / mango keyboardState reads the current layout | `names[current_idx]` / `.layout` |
| driftwm keyboardState reads the current layout | `.Ok.Layout` of `driftwm msg --json layout` |
| micToggle toggles the default source (per WM) | `wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle` |

### Clock, notification, wifi and bluetooth toggle (`bar_exec_checks.py`, stubbed)
| Check | Expected |
|-------|----------|
| control: a command with another store tool | not run |
| clock corpus covers every bar | at least 10 bars |
| clock default / alternative, rendered for a fixed time | `12 Dec \| 05:36 PM` / `05:36 PM` |
| wifi and notification modules | `return-type` `json`, tooltip left on |
| no bar or panel command closes all notifications | no `swaync-client -C` / `--close-all` |
| notification / wifi exec corpus | one script shared by at least 3 bars |
| notification emits one json object per swaync event | 6 events give 6 objects |
| notification icon and count (none, notification, inhibited, dnd with and without count) | idle, unread or do-not-disturb glyph, count only when above 0 |
| notification tooltip (same 6 events) | count summary, `Do not disturb: on/off`, `Right click to turn it off/on` |
| wifi wins over ethernet | wifi glyph alone, no SSID in the bar text |
| wifi tooltip | connection name (HTML-escaped once), device, signal and frequency, IP, gateway, DNS, click hint; no `Network` line when the connection name equals the SSID, including `:` and `\` |
| wifi tooltip, renamed connection | starts with `Network <ssid>`, then the connection name and the same rows |
| ethernet | wired glyph alone; a docker `connected (externally)` link is skipped |
| ethernet tooltip | speed, IP, gateway, comma-joined DNS; unknown speed and empty / `--` rows dropped |
| only an externally connected link | offline glyph alone, `Not connected.` tooltip |
| bluetoothToggle is one command on all bars | one distinct string |
| bluetoothToggle while powered | `show`, `power off` |
| bluetoothToggle while off | `show`, `rfkill unblock bluetooth`, `sleep 1`, `power on`, in order |
| coffee, volume right, notification right and mango layout clicks (stubbed) | `waybar-panel close` (`close notifications` for the notification) runs first, the action still happens in the same click |
| a failing close | the click action still runs |
| bar behaviour checks ran to the end | at least 30 results, empty stderr |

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
| jq parses each generated config | bar configs, `control-center.json` and `calendar.json` are objects or arrays; at least 10 files |
| all snippets pass bash -n | every `exec` / `on-click*` string of every bar and every panel command (at least 50 collected) |
| controls | monitor-name parser; pulseaudio tooltip matcher rejects a missing, stale or reordered hint and a missing click command; the control matcher rejects a bare `wpctl`, the source instead of the sink, a non-toggle and another or missing scroll step; fixtures cover widgets on and off and both hyprland keyboard branches; power-verb matcher and stray-verb detector; `bar_state` / color parsers; undefined css color detector; airplane signal and mode parsers; the panel handles every mode `airplane.sh` prints; undefined-module detector; snippet collector; no-monitors variant effective; `waybarLayout` non-empty; `cpuHotTemp` defaults to 90 and reaches every exec; a fifth host with a different `cpuHotTemp` per waybar shows each passes its own; `custom/performance` equal under two hostnames; `performance.py` and its module definition name no host or machine type (with a detector control); the performance exec / click matchers reject other commands; the calendar matchers reject another bar's paths, a plain start, a bare `pkill` and a clock with a tooltip, calendar block, extra click or changed format / locale; fixtures cover swaync on and off; the click collector catches a bypassing command, another click key and a missing one; the panel-name parser; the patched-swaync detector rejects the stock package; a terminal override reaches every performance click; jq rejects truncated JSON; bash -n rejects an unterminated `if`; the always-shown detector rejects an empty off text and accepts an off line with a glyph span |

### control center logic (`check-nixos-waybar-control-center.sh`)
| Check | Expected |
|-------|----------|
| control: the gi blocker makes an import fail | non-zero exit |
| 80% and 21% discharging; 20% and 6%; 5% and 0% | `normal`; `low`; `critical` |
| alt and class; tooltip | same state; names the battery level |
| text with a system battery (80, 21, 20, 6, 5, 0, 100%) | the percentage with one leading space |
| text while charging, full or not charging; in airplane mode | still the percentage |
| text without a system battery (no supply, mains only, unreadable capacity, scope=Device only, any airplane mode) | empty string, not even a space |
| text with a scope=Device and a system battery | the system battery's percentage |
| 3% charging or full | `normal` |
| scope=Device battery | ignored, alone or ahead of the system battery |
| mains and unreadable capacity; no supply | skipped; `normal` |
| fake airplane `airplane` / `wifi-off` / `online` | `airplane` / `airplane` / `normal` with matching tooltip, bin only asked for `status` |
| broken airplane output; priorities | `normal`; low battery wins over airplane, airplane shows on a healthy battery |
| `bar_state` | table of battery, charging and airplane combinations |
| `layout_label` | compositor names map to the `format-*` label, unknown names pass through |
| `time_left` | energy and charge readings; empty for zero rate, no readings, charging |
| `health` | `energy_full/energy_full_design`, else `charge_*`; rounded, capped at 100; `None` for no, partial, mixed, zero-design or unreadable readings |
| `battery()` health; `status` with health files | reports capacity and health (`None` without readings); tooltip unchanged |
| `time_to_full` | energy and charge readings while `Charging`; `0h 00m` when full; empty for now > full, zero rate, no full reading, any other status |
| `battery()` status and `to_full` | charging reports `to_full` and no `time`; discharging the reverse |
| `battery_tip` | `... until empty`, `... until full`, else the status |
| `airplane_status` / `airplane_mode` | (mode, tooltip); missing tooltip empty; both empty for broken output, no `alt`, no command; `airplane_mode` is the mode |
| `mic_tip` | `No microphone` without a volume reading; device name, `Live` / `Muted`, volume % (also above 100); state alone without a name; no % when unparsable |
| `bluetooth_tip` | `Bluetooth is off` (no device asked); on with `Nothing connected`; connected devices in order, battery % when reported; each asked by address |
| `smooth_outline` | radius clamped to half the small side / 1.528665; one move, four (line + three cubics); closed; inside and touching all four edges (plus a bounds-test control) |
| `parallel_outline` (inset 0 and 0.5) | 25 points per cubic; every point `pad - inset` from the tile outline; inside the rectangle shrunk by `inset` and touching it on all sides |
| hooks unset, empty, or `CC_RENDER` alone | no dump scheduled, nothing rendered, no file |
| `CC_GEOMETRY_DUMP` alone; with `CC_RENDER` | dump file with the panel rectangle, no render; dump and render to the given path |
| `status` with both hook variables set | writes neither file |
| control: the panel was built on the stub | one stub application |
| opening the panel | starts nothing, even with a stale `closeNotifications` key |
| second toggle | closes without starting anything |
| bluetooth tile gesture | one, on the secondary button; runs `bluetoothToggle` and keeps the panel open |
| bluetooth tile left click | runs `bluetoothOpen` and closes |
| airplane tile right click | runs `airplaneMenu` as given and closes |
| close action | `close` is registered on the application and dismisses the panel |
| surfaces | every click catcher has exclusive zone 0 |
| `bluetoothToggle` null | no gesture |
| suspend, reboot, poweroff | first click starts nothing, second runs the command and closes |
| arming another power button; expired confirmation | suspend does not run |
| keyboard and weather tooltips | full value, then `Click to change the layout` / `Click to open wttr.in in the browser`; the hint alone when the value is empty |
| bluetooth tooltip hints | open and right-click hints, on/off wording follows the adapter; only the hints of the configured commands |

### calendar popup logic (`check-nixos-waybar-calendar.sh`)
| Check | Expected |
|-------|----------|
| control: module imported with gi blocked | `import gi` fails |
| `parse_first_weekday` | `locale first_weekday week-1stday` output gives Monday = 0 weekdays; empty, short, out of range or unreadable input gives Sunday |
| `first_weekday` | asks the command for both values under `LC_ALL=<locale>`; no locale (command not run), missing or hanging command give Sunday |
| week numbers | ISO for Monday weeks (28 Dec 2026 is 53 of 2026), else `%U` (27 Dec 2026 - 2 Jan 2027 is 52 in December, 0 in January) |
| opening state and shared selection | Month on today; tabs, year pick, year stepper and month click share one year and month |
| Week view | first week of another month, current week in the current month; a stepped week survives tabs, is forgotten when month or year changes; a straddling week belongs to the later month, the current one to today's |
| Today; year grid; limits | resets from anywhere; opens at year - 5, pages by 12, closes on tab switch; month, week, year and grid stop at the limits |
| scroll | month, week or year by view; year over the year stepper; pages the open year grid |
| popup wiring (fake widgets) | style loaded, first day from the configured command; tabs, arrows, year grid, month cells, Today and wheel update the titles, day grid, today / outside / week-number labels |
| closing and reopening | opening starts nothing; second activation closes; reopening is fresh and rereads today; `CC_VIEW` values |
| close action and surfaces | `close` dismisses the open popup and does not open a closed one; every click catcher has exclusive zone 0 |
| dismissal | Escape and a backdrop click close, clicks inside and other keys do not; losing focus closes only after having had it; with two monitors the popup goes to the pointer's |
| `CC_GEOMETRY_DUMP` / `CC_RENDER` | inert unset or with `CC_RENDER` alone; dump, and dump plus render |
| entry point and surface | `toggle` passes config and style; `CALENDAR_SURFACE` selects the module, else `control-center.py` |

### performance module (`check-nixos-waybar-performance.sh`)
| Check | Expected |
|-------|----------|
| full machine: row order and values | CPU, GPU, VRAM, RAM, Swap, Disk; Disk ends in `% used` |
| text, alt and class; tooltip | same level; wrapped in `<tt>` |
| filesystem of 2 TiB | shown in TiB |
| one reading missing (CPU sensor, `/proc/stat`, GPU load, GPU temperature) | the other value stays, no dangling slash |
| CPU or GPU row with nothing; `MemAvailable` or `SwapFree` missing; unreadable filesystem | only that row vanishes |
| no swap; unused swap | no Swap line; `0 / 8.0 GiB` |
| nothing readable | `No performance data`, `normal` |
| video memory of 2 GiB; 1 MiB less | VRAM row; none |
| two dedicated cards, either order | the larger one |
| connector entry `card0-DP-1` | not a card |
| suspended card beside an awake one; alone | the other GPU shows; no GPU or VRAM row |
| sensor and idle-counter reads of a suspended card (with an awake-card control) | none |
| fake `nvidia-smi`: figures, `[N/A]`, failure | fill GPU and VRAM; that value drops alone; nothing added |
| nvidia card against a smaller / larger sysfs card | the larger one |
| suspended NVIDIA card | `nvidia-smi` not run; the other GPU shows |
| CPU and GPU at 80, 89, 90 °C, no `--cpu-hot` | `normal`, `normal`, `hot` |
| `--cpu-hot` 72 and 99: CPU at limit -1, limit; GPU at 89, 90 °C | the CPU follows the limit, the GPU keeps 90 |
| swap just below and at 95 %, full VRAM, RAM or disk, coolant at 45 and 46 °C; full CPU or GPU usage | the icon is `hot` while any tooltip value is red, else `normal`; usage never turns it |
| 9.94, 9.96, 10 GiB used; a 9.96 GiB total | `9.9`, `10`, `10`; `10` |
| full CPU, GPU, memory and disk; hot non-CPU sensor | `normal` |
| `coretemp`, `zenpower`, `cpu_thermal`; `x86_pkg_temp` zone | read as the CPU temperature |
| xe and i915 idle residency of 200, 1000, 0, 1800 ms in a 1000 ms sample | 80, 0, 100, 0 % load |
| with `--cpu-limit`: CPU, GPU edge and junction around 95 % of their limits, a lower `temp*_crit`, no `temp*_crit`, a larger second card | the panel's limits and fallbacks (100 / 110), a `Junction` row, the pinned card and sensor |
| liquid sensors configured, not configured, unreadable, one of two | a `Liquid` row in the CPU / GPU section; otherwise the tooltip is unchanged; red above 45 °C |
| `--color-*` around the temperature, liquid, usage and share limits | temperatures green/orange/red; usage plain, marked from 85 %; memory and disk plain, orange from 85 %, red from 95 %; labels plain |
| sections and rows with all, some or none of the sensors (laptop-like: no liquid, junction, RAM or disk sensor); configured disks (plain and mapped device, unmounted); RAM and disk temperature limits | headers only for sections with rows; one aligned row per mounted disk; RAM 55 / 70 °C, disk 85 / 95 % of `temp1_max`, both can turn the icon red |
| busy percentage and idle residency both present | the busy percentage |
| unpatched run on an empty root | exactly one JSON line, no data |
| unpatched run with `PERF_DISK` set | a Disk row |

### one panel at a time (`check-nixos-waybar-panel.sh`)
Panels: calendar, control-center, notifications, performance, volume, network, bluetooth, airplane-menu.

| Check | Expected |
|-------|----------|
| controls | `busctl`, `swaync-client`, `vicinae` resolve to the stubs; the three popups (calendar, control center, shelf) have different bus names; the detector sees all nine open at once |
| every ordered pair: A open, toggle B (72) | only B open, exit 0 |
| every panel toggled twice (9) | nothing open, never a second copy |
| every panel toggled a third time (9) | open again |
| resident popups | reopened over D-Bus without a second start; closed by another panel they stay resident |
| `close` and `close NAME` for each name, with all nine open | only NAME stays; `close airplane-menu` leaves vicinae alone; `close` closes vicinae and drops the pid files |
| `close` with nothing open | exit 0, `vicinae close` not called |
| swaync and popups not running | toggle still opens |
| a window the user closed | the next toggle opens it |
| reused pid in the pid file | `close` and `toggle` spare that process; with the right start time it is closed (control) |
| empty, garbage and dead-process pid files | `close` succeeds and removes them |
| windows and vicinae list the bar did not open | survive every toggle and close |
| unknown panel or subcommand | exit 2, the open panel stays |
| window or airplane list still starting (each of the 5) | toggle again, `close`: nothing opens; toggle another or notifications: only that one; `close NAME`: it still opens; control: left alone it opens |
| launcher that hands over and exits, then `close` | the late `run` opens nothing and leaves no note |
| `run` without a note | starts nothing, exit 0 |
| closed by hand, clicked, still starting (stale note left behind) | toggle again: nothing opens; toggle another: only that one |
| popup still starting, not on the bus (all three) | `close`, another panel or popup: its process is killed and only the other opens; `close NAME` and control: it opens |
| two clicks at once | same panel: the second closes the first; two different ones (windows, list, popups): exactly one open |
| lock | held by neither a launcher, an opened window or list, a popup process started by `toggle`, nor what `swaync-client` leaves running (control: a held lock is detected) |
| stubs | no unexpected call |
