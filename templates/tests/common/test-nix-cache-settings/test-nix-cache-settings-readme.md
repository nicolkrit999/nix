# test-nix-cache-settings

Guards the binary-cache wiring (substituter/key pairing, attic netrc, cachix priority), the rebuild-alias push gating, the push tokens staying off process argv, the nix-sweep TOML and binary install, and the nh/GC settings, on fake NixOS, darwin and standalone home hosts.

## Run

From the repo root:

```bash
bash templates/tests/common/test-nix-cache-settings/check-common-nix-cache-settings.sh
```

From inside the directory:

```bash
bash check-common-nix-cache-settings.sh
```

## How it works

`01-scenario-nix-cache-settings.nix` exposes one `check-*` attr per check, each `"ok"` or `"FAIL: ..."`. The runner evaluates the whole attrset once (`builtins.toJSON`), prints a PASS/FAIL line per check and exits 1 on any failure. Eval only, no builds.

No real host is evaluated. The `nixos` fake host is `template-host-minimal` (`templates/tests/lib/fixture-host.nix`), the `darwin` one comes from `lib/fixture-host-darwin.nix` with only the cache, nh, sweeps, shell-alias and secret modules; both set `attic`, `cachix` (push on), `nh` and `commonSopsSecrets` themselves (fake public key, attic URL built from the `krit.services.nas.host` default as the real hosts do). The homes install checks run on `homeConfigurations."krit@template-host-minimal"` with nix-sweeps forced on (reported `ok` when the flake hides `homeConfigurations` on Darwin). The one real-host check is a source lint of the `publicKey` / `cacheName` literals in `hosts/*/default.nix`, without evaluating them. Nothing secret is hardcoded: keys, URLs and hosts are read from the config and compared against each other. TOML is parsed with `builtins.fromTOML`. Controls use `extendModules` to prove each check can fail. Push gating compares the `sw`/`upd` alias text (presence of `attic push ` / `cachix push `) and the `attic-push`/`cachix-push` aliases against each cache's `enable && push`; the push controls force each combination on the `nixos` fake host so both directions of the gate are exercised. Token-on-argv: no alias may contain `attic login` or `env CACHIX_AUTH_TOKEN=`; with cachix push and an `authTokenPath`, every `cachix push ` must be preceded by `CACHIX_AUTH_TOKEN="$(cat <authTokenPath>)"` (a shell assignment prefix, never an argument); the HM `attic/config.toml` exists iff attic `enable && push` and its `servers.nas-push` holds only `endpoint` (= `serverUrl`) and `token-file` (= `authTokenPath`), read from the `pkgs.formats.toml` derivation's `value` attr without building it. nix-sweep is matched by `lib.getName`. The nix-sweeps module checks and controls force `myconfig.nix-sweeps.enable` on (or off for the disabled check) on their own fixtures. A `fromTOML` error is not catchable by `tryEval`, so the TOML control uses a quoted `gcn` (parses fine, wrong type).

## Checks

### Per fake host (nixos, darwin)

| Check | Expected |
|-------|----------|
| substituter-key-pairing | every substituter (`substituters` + `extra-substituters`) has a trusted key: `*.cachix.org`/`cache.nixos.org` -> `<host>-1:`; attic -> `<cacheName>:` |
| substituter-nonempty | at least 2 substituters (pairing check is not vacuous) |
| no-connect-timeout | no substituter URL contains `connect-timeout` |
| attic-priority | exactly one attic substituter, `?priority=10` |
| attic-key-prefix | attic `publicKey` starts with `<cacheName>:` |
| attic-netrc-host | `attic-netrc` has `machine <krit.services.nas.host> password` (port stripped) |
| attic-netrc-file-set | `nix.settings.netrc-file` == the sops template path |
| push-alias-gating | `sw` and `upd` contain the attic/cachix push command iff that cache's `enable && push`; `attic-push`/`cachix-push` aliases exist iff the same |
| push-token-off-argv | no alias has `attic login` or `env CACHIX_AUTH_TOKEN=`; each `cachix push ` has the `CACHIX_AUTH_TOKEN="$(cat <authTokenPath>)"` prefix; `attic/config.toml` present iff attic `enable && push`, `nas-push` = only `endpoint` + `token-file` matching the options |

### nix-sweeps module (minimal fixture)

| Check | Expected |
|-------|----------|
| sweeps-toml | `keep-min` is an int equal to `gcn`; `remove-older` == `gcd`; default non-interactive, ask interactive |
| sweeps-nix-sweep-installed | `nix-sweep/presets.toml` is generated and `nix-sweep` is in `environment.systemPackages` or HM `home.packages` |
| sweeps-disabled-no-presets | with nix-sweeps off: no `presets.toml` and no `nix-sweep` in `environment.systemPackages` |

### NixOS fake host only

| Check | Expected |
|-------|----------|
| cachix-pairing-and-priority | `https://<name>.cachix.org?priority=20` in `substituters`, `publicKey` trusted and prefixed `<name>.cachix.org-1:` |
| no-cosmic-cachix | neither a `cosmic.cachix.org` substituter nor a trusted key in `nix.settings` (substituters and extra-substituters) |
| nh-flake | `programs.nh.flake == /home/krit/nix` |
| gc-exclusive-with-nh-clean | `nix.gc.automatic == false` while `programs.nh.clean.enable == true` |

### Darwin fake host only

| Check | Expected |
|-------|----------|
| nh-flake | HM `programs.nh.flake == /Users/krit/nix` |
| nh-clean | HM `programs.nh.clean.enable == true` |

### Standalone homeConfigurations

| Check | Expected |
|-------|----------|
| homes-nix-sweep-installed | every home config that generates `nix-sweep/presets.toml` has `nix-sweep` in `home.packages` |
| homes-presets-nonempty | the `krit@template-host-minimal` home with nix-sweeps forced on generates presets, so the homes install check and its control do not run over nothing |

### Controls (the nixos fake host via `extendModules`, sweeps ones on the minimal fixture)

| Check | Expected |
|-------|----------|
| no-cosmic-cachix-in-sources | `nix-nixos.nix` and `build.yml` do not mention `cosmic.cachix.org` (a global check, not per host) |
| cosmic-cachix-sources-readable | both files contain `hyprland.cachix.org`, so the source scan above is not vacuous |
| cosmic-cachix-detected | a mutant nixos host with a cosmic substituter and key is reported (2 problems) |
| wrong-key-detected | mismatched cachix/attic keys make the pairing check report problems |
| attic-netrc-port-stripped | `https://attic.example:8443` -> `machine attic.example`, no `8443` |
| attic-netrc-path-stripped | `https://attic.example/sub/path` -> `machine attic.example` |
| attic-empty-url-asserts | empty `serverUrl` fires the serverUrl/cacheName/publicKey assertion |
| attic-missing-secret-asserts | `authTokenPath` without a matching sops secret fires the second assertion |
| fixtures-no-failed-attic-assertions | no attic assertion fails on the two fake hosts |
| sweeps-gcn-tracks-option | `gcn = "7"` gives int `keep-min = 7` |
| sweeps-quoted-gcn-not-int | a quoted `gcn` yields a non-int, proving the int check bites |
| push-both-on | attic and cachix `enable = push = true`: gating and token-off-argv hold, both push aliases exist |
| push-attic-off | attic `push = false`: gating and token-off-argv hold (no `attic/config.toml`), `sw` has no attic push |
| push-cachix-off | cachix `push = false`: gating and token-off-argv hold, `upd` has no cachix push |
| push-cachix-disabled-push-true | cachix `enable = false, push = true`: gating and token-off-argv hold, no `cachix-push` alias |
| push-both-off | both `push = false`: gating and token-off-argv hold, `sw` equals `sw` with both caches disabled |
| token-argv-detected | mutant aliases (`attic login ...`, `env CACHIX_AUTH_TOKEN=...`, bare `cachix push`) are each reported by push-token-off-argv |
| attic-config-token-detected | a mutant `attic/config.toml` with an inline `token` and no `token-file` is reported (extra key, token-file mismatch) |
| nix-sweep-missing-detected | dropping `nix-sweep` from the fixture's `environment.systemPackages` makes the system install check report a problem |
| home-nix-sweep-missing-detected | dropping `nix-sweep` from the minimal home's `home.packages` makes homes-nix-sweep-installed report a problem |

### Host sources (lint, no eval)

| Check | Expected |
|-------|----------|
| host-sources-attic-key-pairing | every `hosts/*/default.nix` that sets `publicKey` has one `cacheName` and a key starting with `<cacheName>:`; all such hosts use the same key; at least one host sets it |
| control-host-sources-attic-lint-bites | synthetic sources with a wrong prefix and disagreeing keys are both reported |
