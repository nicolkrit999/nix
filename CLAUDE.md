# NixOS & nix-darwin Configuration

Hosts managed with [denix](https://github.com/yunfachi/denix), which auto-discovers every `.nix` file under the `paths` in `flake.nix` (minus `exclude`). No manual imports.

Add a line here only for a problem actually hit, and keep the detail in `Documentation/`.

## Delegate to agents

If an agent matches the task, use it, even for one follow-up command. Never run package research, `nix flake check`, dry-builds, tests or failure debugging in the main loop. Agents cannot call each other unless they have the tool, so the main loop drives the chain.

| Task | Agent | Then |
|------|-------|------|
| Write or change config (default) | `nix-config-architect` | `nix-checker` |
| Package / option lookup | `nix-package-researcher` | architect |
| Cross-platform / arch, module placement | `nix-compat-checker` | architect |
| Flake check, dry-builds, tests (one test folder per agent) | `nix-checker` | `nix-debugger` on failure |
| Root-cause and fix a failure | `nix-debugger` | `nix-checker` |
| Lint, convention sweep, test audit | `nix-syntax-linter` | architect / test author |
| Write or change tests | `nix-test-author` | linter, then checker |

## Tests

`templates/tests/{nixos,common,darwin}/`, auto-discovered, run with `templates/tests/run-tests.sh` (one test: `--only <name>`); rules and logs in [tests-overview](Documentation/usage/tests/tests-overview.md). **Any test added or modified, including as a side effect of another task and without the user asking for it, goes through the `adding-nix-tests` skill; it isn't done until `nix-syntax-linter` has audited it.**

## ⛔ `stateVersion` is NEVER bumped

`system.stateVersion`, `home.stateVersion` and `constants.homeStateVersion` / `darwinStateVersion` are frozen per host at its first install. Never change them, including on channel bumps: they gate stateful defaults (database majors, HM program defaults, on-disk migrations) and the effects are one-way. Adopt new defaults one option at a time instead.

## Hosts

| Host | Arch | Kind |
|------|------|------|
| `nixos-desktop`, `nixos-laptop` | x86_64-linux | NixOS |
| `Krits-MacBook-Pro` | aarch64-darwin | nix-darwin, no physical machine (CI only) |
| `Nicol-NAS` | x86_64-linux | home-manager only |

`nixos-desktop-2` / `nixos-laptop-2` are clones defined in `flake.nix`; `template-host-minimal` is the template.

## Layout

- `modules/common/`, `users/krit/common/`: both platforms. `modules/{nixos,darwin}/`, `users/krit/{nixos,darwin}/`: one platform.
- `nixos.*` blocks apply to NixOS only, `darwin.*` to Darwin only, `home.*` to home-manager on all. Never change `nixos.*` blocks to fix a Darwin issue.
- The `isDarwin` guard in `flake.nix` hides Linux outputs on Darwin, so `nix flake check` there needs `--impure`.
- `templates/`: non-denix `.nix` files, not auto-discovered; import them manually.

## Denix

- `delib.singleEnableOption <default>` for on/off modules; `delib.moduleOptions` for typed options.
- Related options are flat siblings; `submodule` only for list elements.
- `imports` only inside `nixos.always` / `home.always`, or the rebuild fails.
- Never redeclare the module name as an option.
- Shared constants are `myconfig.constants.<name>`, overridden per host. Theming: `constants.theme.*` and `myconfig.stylix.*`.

## Rules

- **Unstable by default** for research and packages. `pkgsStable` only when the prompt asks ([pkgs-stable](Documentation/usage/denix/pkgs-stable.md)).
- **Secrets:** sops-nix (`.sops.yaml`). The repo is public, never hardcode a secret.
- **`git add` new or renamed files before any nix command**: flakes ignore untracked files.
- Verify with `nix flake check`, then dry-build the affected hosts (`.#nixosConfigurations.<host>.config.system.build.toplevel`, `.#darwinConfigurations.Krits-MacBook-Pro.system`).

## CI

Read [build-workflows](Documentation/usage/ci/build-workflows.md) before changing, debugging or reasoning about any workflow: several odd-looking choices are deliberate. Update it in the same commit, and run `.github/scripts/check-workflow-invariants.py` after a workflow edit.

## Known gotchas

Read the doc before re-investigating. All in `Documentation/usage/gotchas/`.

- [Stylix Qt/KDE/GTK](Documentation/usage/gotchas/stylix-qt-kde-gtk-theming.md): never enable `stylix.targets.qt`.
- [xdg-desktop-portal routing](Documentation/usage/gotchas/xdg-desktop-portal-nixos.md) outside KDE/GNOME.
- [Single Secret Service](Documentation/usage/gotchas/secret-service-single-provider.md): read before touching keyring, wallet, portal or SSH agent.
- [School user `krit-school`](Documentation/usage/gotchas/school-krit-school-user.md): no `krit` in that specialisation.
- [School OneDrive seed](Documentation/usage/gotchas/school-onedrive-sops-seed.md): re-encrypting the sops key alone changes nothing.
- [Hyprland auto-HDR](Documentation/usage/gotchas/hyprland-auto-hdr-fullscreen.md) on fullscreen Chrome.
- [Hyprland rebuild kicks to SDDM](Documentation/usage/gotchas/hyprland-rebuild-kicks-sddm.md).
- [Mango 0.18 config](Documentation/usage/gotchas/mango-0-18-config-pitfalls.md): renamed keywords, 255-char limit.
- [Ryoku specialisation](Documentation/usage/gotchas/ryoku-specialization.md).
- [Coffee mode](Documentation/usage/gotchas/coffee-mode-lid-closed.md): blocks automatic power events only.
