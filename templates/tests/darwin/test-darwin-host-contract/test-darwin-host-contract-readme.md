# test-darwin-host-contract

Eval-only test with two parts. (1) The REAL `Krits-MacBook-Pro`'s own data: identity, `nixbld` gid, sops wiring, homebrew guards, dock path consistency, role names that resolve. The Mac is CI-only and never built locally. (2) Module wiring and checks (users, nix settings, assertions, github key, dock/finder defaults, Tailscale providers, browser opt-out, network-tools, claude-code mcp secrets, kitty) on from-scratch `minimal-darwin` fake hosts that enable only what is under test.

## Run

From the repo root:

```bash
bash templates/tests/darwin/test-darwin-host-contract/check-darwin-host-contract.sh
```

From inside the directory:

```bash
bash check-darwin-host-contract.sh
```

Runtime is about 1 min (lazy eval, no builds).

## How it works

`01-scenario-darwin-host-contract.nix` reads `darwinConfigurations.Krits-MacBook-Pro` only for the checks marked "real host". Everything else uses `templates/tests/lib/fixture-host-darwin.nix` (`fx.mkDarwin { paths; modules; }`, modules off unless enabled); the shared fake host sets uid 502, fish, the `tailscale-app` cask and `commonSopsSecrets`. Each `check-*` attribute is `"ok"` or `"FAIL: ..."`.

`check-darwin-host-contract.sh` runs `nix eval --raw --impure` per check, prints PASS/FAIL, and exits non-zero on any failure.

Controls: injected dangling dock entries with invented app names; cask plus daemon forced on; default browser, `mcpSecrets` overridden, personal module disabled, tailscale cask present/absent, kitty disabled.

## Checks

### users

| Check | Expected |
|-------|----------|
| `system.primaryUser` | `== constants.user` |
| `constants.user` (real host) | `krit` |
| `users.users.<user>.uid` | `== constants.uid` |
| `constants.uid` (real host) | `501` |
| `users.knownUsers` | contains the user |
| `users.users.<user>.home` | `/Users/<user>` |
| HM `home.homeDirectory` | `== users.users.<user>.home` |
| `environment.shells` | contains the user's shell at `/run/current-system/sw` |

### system

| Check | Expected |
|-------|----------|
| `ids.gids.nixbld` (real host) | `350` |
| `nix.gc.automatic` | `false` |
| `nix.settings.experimental-features` | includes `flakes`, `nix-command` |
| `nixpkgs.hostPlatform.system` (real host) | `aarch64-darwin` |
| `config.assertions` | none failing |

### sops

| Check | Expected |
|-------|----------|
| `SOPS_AGE_KEY_FILE` env, `sops.age.keyFile`, `sops.environment.SOPS_AGE_KEY_FILE` (real host) | all equal |
| `sops.age.keyFile` (real host) | under the user's home |
| `sops.age.sshKeyPaths`, `sops.gnupg.sshKeyPaths` (real host) | `[]` |
| `nix.extraOptions` (real host) | `!include <github_fg_pat_token_nix path>` |
| `sops.secrets.github_general_ssh_key` | path `/Users/<user>/.ssh/id_github`, mode `0400` |

### homebrew (real host)

| Check | Expected |
|-------|----------|
| `homebrew.onActivation.cleanup` | not `zap` |
| `homebrew.onActivation.upgrade` | `false` |

### packages (real host)

| Check | Expected |
|-------|----------|
| terminal, fileManager, editor names | real `pkgs` attrs (no silent fallback) |

### dock / finder

| Check | Expected |
|-------|----------|
| `dock.persistent-apps` (real host) | every `/Applications/Nix Apps/<X>.app` / `~/Applications/Home Manager Apps/<X>.app` entry matches an installed package (`longName`/`pname` of `systemPackages` resp. HM `home.packages`) |
| control (real host) | injected dangling HM and Nix Apps entries (invented app name) are both flagged |
| `dock.autohide`, `finder.AppleShowAllExtensions` | `true` |

### tailscale providers

| Check | Expected |
|-------|----------|
| `darwinCaskPresent` and `services.tailscale.enable` | never both true (one provider) |
| control | cask plus daemon enabled is flagged |

### home-packages browser opt-out (fixture)

| Check | Expected |
|-------|----------|
| `constants.browser = ""` | no firefox / librewolf / chromium in `systemPackages` |
| control | default `constants.browser` adds firefox |

### network-tools (fixture)

| Check | Expected |
|-------|----------|
| control | `tcpdump` in `systemPackages` |
| Linux-only tools (ethtool, iw, ntopng, suricata, ptcpdump, rsyslog, wavemon, sane-airscan, traceroute, wireless-tools) | absent from `systemPackages` |

### claude-code mcp secrets (fixture)

| Check | Expected |
|-------|----------|
| `claude-code-personal.mcpSecrets[].sopsSecret` | list non-empty (module default), each is a `sops.secrets` key |
| control | overriding `mcpSecrets` replaces the declared secrets |
| control | personal module disabled declares no mcp secret |

### tailscale flag (fixture)

| Check | Expected |
|-------|----------|
| `darwinCaskPresent` | `true` with the `tailscale-app` cask |
| control | without the cask it is `false` |

### kitty (fixture)

| Check | Expected |
|-------|----------|
| kitty `macos_option_as_alt` | `yes` |
| control | kitty disabled: not set |
