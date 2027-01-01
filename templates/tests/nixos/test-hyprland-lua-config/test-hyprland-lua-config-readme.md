# test-hyprland-lua-config

Guards the Hyprland 0.56 Lua configuration on a from-scratch fixture host: rendered config is valid Lua, no legacy `hyprctl dispatch` syntax survives, hypridle chain is sane, and the HM/waybar workarounds are still wired in.

## Run

Via the suite runner (from the repo root): `bash templates/tests/run-tests.sh --only nixos-hyprland-lua-config` (name as shown by `--list`).

From repo root:

```bash
bash templates/tests/nixos/test-hyprland-lua-config/check-nixos-hyprland-lua-config.sh
```

From inside the directory:

```bash
bash check-nixos-hyprland-lua-config.sh
```

`FLAKE_ROOT=<path>` evaluates another copy of the repo. Runtime is about one minute (one evaluation of the fixture host and its specialisations). Nothing is built: every script is read from its derivation, never from a realised output.

## How it works

`01-scenario-hyprland-lua-config.nix` builds one fixture host on `template-host-minimal` (Hyprland with sample monitors, window rules and `execOnce` strings, hypridle, and the `home` and `school` specialisations of `users/krit`) and checks it and every specialisation whose home-manager Hyprland is enabled (discovered dynamically; home-manager is read under each variant's own `myconfig.constants.user`, so the `krit-school` specialisation is covered). One thing is read from a host directory: the `hyprland-jetkvm-teardown` unit exists only in `hosts/nixos-desktop/home.nix`, so that file is imported as source (with a stub `delib.host`, no host evaluation) and the unit injected into the fixture. Moving the unit into a module would remove this. `results` maps variant to check to `"ok"` / `"FAIL: <detail>"`. The shell script prints each as PASS/FAIL, then pipes the rendered `hypr/hyprland.lua` through `luac -p` (Lua 5.4) and the `universal-lock` script through `bash -n`. The `universal-lock` text is the derivation's `text` attribute (exactly what `writeShellScriptBin` writes, shebang included), not `builtins.readFile` of its output: realising it would build its `noctalia` input from source on CI, which is in none of the CI caches, and greps the sources for the legacy form.

The legacy-dispatch scan covers the rendered lua, `hypridle.conf`, the waybar config, `universal-lock`, all user service Exec lines and the jetkvm teardown script (read from its `.drv` with the string context kept, never from an unbuilt output, so it passes on an empty store; the waybar version is read from its `.drv` path name); every `hyprctl dispatch` must be followed by `'hl.`. Caelestia's logout script is covered by the repo-wide source grep because the fixture does not enable it. Controls prove the matchers bite (legacy text flagged, lua text accepted, `luac` rejects `A`, the waybar version parser rejects `0.15.0`).

## Checks

### Per variant (fixture host and its Hyprland specialisations)
| Check | Expected |
|-------|----------|
| `lua-text-nonempty`, `config-type-lua` | rendered file exists, `configType == "lua"` |
| `no-json-unicode-escape` | no `\u00` in hyprland.lua |
| `no-legacy-dispatch` | every `hyprctl dispatch` uses `'hl.` form |
| `hypridle-three-listeners`, `hypridle-timeouts-increase` | 3 listeners, strictly increasing timeouts |
| `hypridle-dpms-lua` | off/on use `hl.dsp.dpms({ action = ... })` incl. `after_sleep_cmd` |
| `universal-lock-present` | `universal-lock` is in `home.packages` and its derivation carries a non-empty script `text` |
| `hypridle-lock-cmd` | `lock_cmd` equals the `universal-lock` package binary followed by the `hyprlock` argument |
| `systemd-no-stop-command` | `systemd.extraCommands` is only the start command |
| `waybar-service-present`, `waybar-lua-dispatch-upstream` | service exists and its waybar derivation is version 0.16.0 or newer (first release with the Lua IPC workspace dispatch) |
| `waybar-version-parser-control` | the drv-path version parser reads `0.15.0` and the comparison rejects it |
| `update-news-disabled` | `settings.config.ecosystem.no_update_news == true` and the rendered lua has `["no_update_news"] = true` inside the `["ecosystem"] = { ... }` block (controls below: `= false` and a `no_update_news` in another block are rejected) |
| `no-auto-hdr-rule-settings`, `no-auto-hdr-rule-rendered` | a `window_rule` with `match.class = ".*"` and `no_auto_hdr = true` in settings, and one `hl.window_rule` block in the rendered lua with both `["class"] = ".*"` and `["no_auto_hdr"] = true` (controls: a non-catch-all class and a catch-all without `no_auto_hdr` are rejected) |
| `hdr-toggle-package-present` | `hypr-hdr-toggle` is in `home.packages` and its derivation carries a script `text` |
| `hdr-toggle-flips-cm-preset` | script reads `colorManagementPreset`, toggles `hdr` / `new=srgb` and applies it through `hyprctl eval` |
| `hdr-toggle-sends-only-output-and-cm` | the `hl.monitor({ ... })` call has exactly the keys `output`, `cm` (control: a call with an extra `mode` key is seen as three keys) |
| `hdr-toggle-no-hardcoded-monitor` | script text has no connector name (`eDP-1`, `DP-2`, `HDMI-A-1`, ...) (control: a text with `eDP-1` is flagged) |
| `xwayland-phantom-rule-*` | `class ^$` + xwayland + `no_focus` rule in settings and rendered lua |
| `jetkvm-teardown-gated-no-ls-pipe` | when a variant has `hyprland-jetkvm-teardown`: `Service.ExecCondition` is set (acts only in a Hyprland session) and the teardown script has no `\| head` (glob over `$XDG_RUNTIME_DIR/hypr/*` instead of `ls`) |
| `scratch-binds-have-window-rules` | every `[workspace special:magic]` bind in hyprland.lua launches a `--class`/`--name` that fully matches the class of a `special:magic` window rule in the same file (the `home` and `school` variants have such binds; the matcher controls below keep it non-vacuous). Guards the `scratch-browser` class regression |
| `no-hyprland-wrapper`, `with-uwsm` | `programs.hyprland.enable` is true and there is no `security.wrappers.Hyprland`, `withUWSM` |

### Script-level
| Check | Expected |
|-------|----------|
| `luac -p hyprland.lua` per variant | exit 0 |
| `bash -n universal-lock` per variant | exit 0 |
| source grep for `hyprctl dispatch` without `'hl.` | no matches |
| controls | the update-news matcher rejects `false` and a key outside the ecosystem block and accepts the true form; matchers flag bad text, the `\| head` matcher discriminates, accept good text, the scratch matcher extracts `--class`/`--name`, flags a bind without rule and a near-miss class (`scratch-browse`) and accepts complete rules, the fixture carries the jetkvm teardown unit, variants cover the fixture and its `home` and `school` specialisations |
