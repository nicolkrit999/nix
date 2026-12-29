# test-driftwm-session

Checks the generated driftwm session (`modules/nixos/programs/de-wm/driftwm/`): key bindings for
terminal and GUI editor/file manager, the autostart and settings the rest of the session relies on,
and the startup script that places the windows on the canvas. Without it a wrong wrapper, a second
keyring or polkit agent, or a placement script that hangs or moves the wrong window only shows up
after logging in.

## Run

From the repo root:

```bash
bash templates/tests/run-tests.sh --only nixos-driftwm-session
bash templates/tests/nixos/test-driftwm-session/check-nixos-driftwm-session.sh
```

In this folder:

```bash
bash check-nixos-driftwm-session.sh
```

## How it works

`01-scenario-driftwm-session.nix` extends the minimal template host with driftwm on, fixture
constants (`nvim`/`yazi` as terminal apps), two startup apps and one camera, then evaluates twins
(GUI apps, extra binds, shell tools off, skwdWall on, no startup entries, touchpad option).

The script part runs `driftwm-startup.sh` with a stub `driftwm` that keeps windows, the monitor with
the pointer and every IPC call in files; `DRIFTWM_STARTUP_*` shorten the waits. The last check builds
only the generated `driftwm-startup.json` and feeds it to the same script, so the option names written
by the module and read by the script cannot drift apart.

driftwm itself is **not** built here: it has no binary cache and compiles from source. The generated
TOML is validated by the home-manager module (`checkConfig`, `driftwm --check-config`) in every real
host build; this test only asserts that the check stays enabled.

`DRIFTWM_STARTUP_SCRIPT=<file>` runs the script checks against another copy, for mutation testing.

## Checks

### Module contract (eval)

| Check | Expected |
|-------|----------|
| terminal editor and file manager | `mod+f` / `mod+c` run `kitty --class <app> -e <app>` |
| GUI editor and file manager | `mod+f` / `mod+c` run the app directly |
| terminalCommand | replaces the terminal in `mod+return`, `mod+f`, `mod+c` |
| taste settings | the module sets no `focus_follows_mouse`, `session`, `trackpad` or `border_width`; `extraSettings` merges with the wiring |
| picker | `mod+shift+p` runs the patched `hyprpicker` by store path |
| extraBinds | add keys and override ours |
| without vicinae and swayosd | no `mod+a`, `mod+shift+a`, `mod+period`, `mod+v`, no caps OSD in `autostart`; media keys use `wpctl` / `playerctl` |
| with vicinae and swayosd | launcher keys run `vicinae`, media keys `swayosd-client`; the caps OSD follows the state from `autostart`, `Caps_Lock` is unbound |
| mod+delete | `spawn loginctl lock-session` |
| polkit | exactly one polkit agent in `autostart` |
| gnome-keyring | home-manager `services.gnome-keyring` off |
| units and portals | home-manager installs no driftwm units and no portals |
| autostart order | wallpaper supervisor, then `execOnce`, then the startup script last |
| skwdWall on | no wallpaperd in `autostart`, startup script kept |
| no startup apps or cameras | no startup script, polkit agent kept |
| disabled outputs | one `wlr-randr --output <name> --off` |
| background | `background.type = "none"` |
| keyboard and screenshots | layout, variant and `XDG_SCREENSHOTS_DIR` from the constants |
| touchpadClickfingerBehavior | unset: no `click_method`; `true` `clickfinger`; `false` `button_areas` |
| config validation | `checkConfig` on with a package |

### Startup script (stub driftwm)

| Check | Expected |
|-------|----------|
| placement: exit status | 0 |
| placement: windows | only the new window matching `appId` (widgets and others skipped) is resized and moved; `appId = null` takes the first new one; no position, no move; first window focused |
| placement: order | apps launched one after another |
| window never appears | logged; the next app is still placed; exit 0 |
| move refused twice | retried until it succeeds |
| resize always refused | six tries, window still moved, exit 0 |
| app repaints late | moved only after the granted size is drawn, ends on target |
| app never takes the size | bounded, logged, centred with the size it has, exit 0 |
| neighbours pushed aside | windows placed earlier return, others are not touched |
| cameras | pointer walked to each monitor before `camera` / `zoom`, ends on the last one, no window focus |
| missing monitor | its camera skipped and logged, the other set |
| unreachable monitor | camera skipped instead of moving another view |
| IPC never answers | exit 1, nothing launched |
| IPC answers late | waits, then places |
| generated config | real option output drives size, position and camera |
