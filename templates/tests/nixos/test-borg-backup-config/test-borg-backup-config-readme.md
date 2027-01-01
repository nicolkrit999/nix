# test-borg-backup-config

Evaluates the two borg-backup modules (`krit.services.nas.desktop-borg-backup` and `laptop-borg-backup`), each on its own from-scratch fixture host, and asserts their borgmatic config: exclude-list hygiene, sops wiring of passphrase and SSH key, repository path, persistent timer, timer-calendar reset, AC-power condition, persisted borg state, SSH hardening, NAS FQDN, check frequency and the empty-secret-path assertions, service and tailscale, and the game-data keep/exclude policy of the exclude lists (run through a real `borg create --dry-run`). No real host is read. The per-module backup time (`18:00` desktop, `10:00` laptop) is asserted only as the contract of the OnCalendar reset (an empty first entry cancels the packaged `daily`).

## Run

Via the suite runner (from the repo root): `bash templates/tests/run-tests.sh --only nixos-borg-backup-config` (name as shown by `--list`).

From repo root:

```bash
bash templates/tests/nixos/test-borg-backup-config/check-nixos-borg-backup-config.sh
```

From inside the directory:

```bash
bash check-nixos-borg-backup-config.sh
```

`FLAKE_ROOT=<path>` evaluates another copy of the repo; by default it is derived from the script location. Runtime is under a minute (two fixture evals plus twins, a borg dry-run, no host builds); the script pulls `borgbackup` and `jq` with `nix shell` when missing.

## How it works

`fixtures.nix` builds the two fixture hosts on top of `template-host-minimal` (`lib/fixture-host.nix`): one borg module each, impermanence and lanzaboote on, and `data-disk` on the desktop fixture only (so both source-directory shapes are covered). `01-scenario-borg-backup-config.nix` exposes every check as `"ok"` or `"FAIL: <detail>"`. The script evaluates the whole scenario once as JSON and prints one PASS/FAIL line per check, exiting non-zero on any failure.

Wiring checks compare two independent sources (the rendered `encryption_passcommand` / `ssh -i` path against `sops.secrets.<name>.path`), so no secret or key path is hardcoded in the test.

Exclude patterns are deliberately NOT required to start with `/`: borg strips a leading path separator from `fm:`/`sh:` patterns and stores archive paths without a leading `/`, so `home/*/x` and `/home/*/x` are equivalent. Whether a pattern really matches is a runtime question (`borgmatic create --dry-run --list`), not covered here.

The `lint-selftest-*` checks run the same lint functions on a planted bad list, proving the lints can fail.

Edge whitespace in exclude patterns is flagged as a tidiness check, not a runtime defect: borgmatic strips every entry and borg trims each patterns-file line, so a stray space has no runtime effect, but the config is tidied anyway. Duplicates are checked both raw and after trimming.

Known real findings (fixed in config, not by this test): the `.clouflared` typo and the `"/home/*/dotfiles "` trailing space.

The game-policy checks (`02-excludes-export.nix` exports each fixture's `exclude_patterns`) build a scratch tree with sample save and re-downloadable paths under `home/u/`, run `borg create --dry-run --list` inside it with the real patterns unchanged (via `--exclude-from`, like borgmatic), and treat what disappears from the listing as excluded. Running real borg matters: borg matches `re:` patterns against the path WITHOUT its leading slash, so a pattern anchored as `re:^/home/...` silently never matches. Fixtures: saves that must stay backed up are Steam `compatdata`, `userdata` and `config`, the Bottles `bottles` prefixes dir, Heroic `Prefixes`, Prism `instances` and a non-Heroic `~/Games` install; re-downloadables that must go are Steam `common`/`shadercache`/`workshop`/`downloading`, lutris `runners`/`runtime`, Bottles `runners`/`runtimes` and a Heroic install (`~/Games/Heroic/<game>`, with `Prefixes` spared).

## Checks

Each row exists once per module (`desktop-` / `laptop-` prefix).

| Check | Expected |
|-------|----------|
| excludes-no-known-typos | no entry contains `clouflared` |
| excludes-unique | no duplicate entries |
| excludes-no-edge-whitespace | no entry has leading/trailing whitespace |
| excludes-unique-after-trim | no duplicates once every entry is trimmed (as borgmatic does) |
| excludes-nonempty-no-blank | list non-empty, no blank entry |
| passcommand-reads-sops-passphrase | `encryption_passcommand == "cat " + sops.secrets.borg-passphrase.path` |
| ssh-identity-is-sops-key | the `-i` argument equals `sops.secrets.borg-private-key.path` and is absolute |
| ssh-command-no-empty-args | no doubled/edge whitespace in `ssh_command` |
| secrets-declared | `sops.secrets` has `borg-passphrase` and `borg-private-key` |
| repo-ends-with-hostname | repository is `ssh://...` and ends with `/<networking.hostName>` |
| repo-label | label `nas-repo` |
| sources-are-user-home-and-persist | `source_directories` is exactly `/home/<constants.user>` and `/persist` (order ignored), plus `/mnt/data/games` and `/mnt/data/files` exactly when `krit.services.data-disk` is enabled (desktop fixture) |
| persist-excludes | `/persist` is a source and the six excludes (`/persist/.snapshots`, `var/lib/{docker,containers,flatpak}`, `var/tmp`, `var/cache/fscache` under `/persist`) are all in `exclude_patterns` |
| own-config-only | only this module's configuration key exists (`desktop-data` / `laptop-data`) |
| timer-persistent | timer is `Persistent` |
| timer-resets-packaged-calendar | `OnCalendar` head is `""` followed by exactly one non-empty entry (`18:00` desktop / `10:00` laptop) |
| ac-power-condition | laptop: `systemd.services.borgmatic.unitConfig.ConditionACPower == ""`; desktop: no override |
| persists-borgmatic-state | `/var/lib/borgmatic` is persisted with impermanence on and absent on an impermanence-off twin |
| borg-base-directory | borgmatic `borg_base_directory == "/var/lib/borgmatic"` |
| ssh-identities-only-and-pinned | `ssh_command` has `IdentitiesOnly=yes` and no `StrictHostKeyChecking` option |
| repo-host-is-nas-fqdn | repository host equals `myconfig.krit.services.nas.host` and contains a dot (not the bare alias) |
| checks-frequency | every borgmatic check has `frequency = "2 weeks"` |
| excludes-secrets-and-dotfiles-private | excludes contain `/home/*/.ssh` and `/home/*/dotfiles-private`, not `/home/*/wallpapers-repo` |
| empty-secret-path-assertions-fire | no borg-backup assertion fails on the fixture host; forcing `passphraseFile` / `sshKeyPath` to `""` (extendModules) fires exactly one assertion each |
| excludes-signing-key | if `myconfig.services.lanzaboote` is enabled (it is on both fixtures), its `pkiBundle` is under `/persist/` and is an entry of `exclude_patterns` (the Secure Boot signing keys never go to the NAS repository); vacuous only when the module is off, the selftest below proves the rule can fail |
| service-exists | `services.borgmatic.enable` and `systemd.services.borgmatic` defined |
| tailscale-enabled | `services.tailscale.enable` |

### game data policy (per module)
| Check | Expected |
|-------|----------|
| game-saves-not-excluded | none of the save-bearing sample paths is dropped by a real borg dry-run |
| game-redownloadables-excluded | every re-downloadable sample path is dropped by a real borg dry-run |

### selftest
| Check | Expected |
|-------|----------|
| selftest-detects-saves-excluded | a planted blanket `/home/*/.local/share/Steam` exclude drops the Steam saves sample (the keep check can fail) |
| selftest-detects-redownloadables-kept | an empty exclude list drops nothing (the exclude check can fail) |

### lint self-test
| Check | Expected |
|-------|----------|
| lint-selftest-typo / duplicates / trimmed-duplicates / edge-whitespace | each lint flags exactly the planted bad entries |
| lint-selftest-signing-key-rule | the signing-key exclusion rule accepts a listed `/persist/` path and "module off", and rejects an unlisted path and a listed path outside `/persist/` |
