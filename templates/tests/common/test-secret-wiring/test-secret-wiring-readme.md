# test-secret-wiring

Checks that every sops secret name, path, owner and consumer lines up, on fake NixOS, darwin and standalone home hosts, plus a few checks on the real hosts' own data.

## Run

From the repo root:

```bash
bash templates/tests/common/test-secret-wiring/check-common-secret-wiring.sh
```

From inside the directory:

```bash
bash check-common-secret-wiring.sh
```

## How it works

`01-scenario-secret-wiring.nix` exposes one `check-*` attr per check, evaluating to `"ok"` or `"FAIL: ..."`. The script runs `nix eval --raw --impure` per attr and prints PASS/FAIL, exiting 1 on any failure. Eval only, no builds. NixOS and standalone-home checks are skipped when the flake hides `nixosConfigurations` (Darwin IFD guard).

No secret values are read: the sops yamls are only scanned for top-level key names. Expected paths are derived independently (`/run/secrets/<name>`, `/home|/Users/<user>/.ssh/...`).

Fake hosts:

- `nixos`: `template-host-minimal` (`lib/fixture-host.nix`) with `templates/krit/sops/service-wiring.nix`, `commonSopsSecrets`, `claude-code-personal`, attic/cachix, tailscale, NAS smb + opencloud-mount + desktop borg, and the school, guest and secure-travel specialisations.
- `darwin`: `lib/fixture-host-darwin.nix` with the secret-consuming modules (caches, claude-code, thunderbird, darwin NAS modules), the `tailscale-app` cask and the PAT `!include`.
- `home`: `homeConfigurations."krit@template-host-minimal"` with claude-code and a two-entry `mcpSecrets` override (the NAS shape).
- `fake-host-sops.yaml` (key names only) stands in for a host's `defaultSopsFile`; `fake-thunderbird-sops.yaml` does the same for the thunderbird accounts.

Real hosts are used only for their own data: `real-hosts-sopsfiles-and-keys` evaluates nixos-desktop, nixos-laptop and Krits-MacBook-Pro (every secret they declare must exist in its yaml), and the source lints (`github-pat-include`, `host-sources-token-paths`) read their `.nix` files without evaluating them.

The standalone `claude-mcp-*` launchers (home-only, `claude-code-personal.nix`) must read the HM sops path (`~/.config/sops-nix/secrets/<name>`, because `/run/secrets` does not exist for standalone home-manager) and keep the secret out of argv. The `claude` wrapper is installed only for `moduleSystem == "home"`; it exports only the static `mcpEnv` values and must not read any secret.

## Checks

| Check | Expected |
|-------|----------|
| mcp-secrets-declared | every `krit.programs.claude-code-personal.mcpSecrets[].sopsSecret` is in `sops.secrets` with owner = user, path `/run/secrets/<name>`, common sops file (catches the Darwin declaration drifting from the `mcpSecrets` list it derives from) |
| mcp-secrets-gated-on-personal | control on every fake host: with `claude-code-personal.enable` forced off none of the `mcpSecrets` is in `sops.secrets`, forced on all are (secrets are declared only while the personal layer is enabled) |
| mcp-secrets-in-yaml | each such key exists in the common yaml |
| mcp-nas-home-wrapper | home fake host: `claude` wrapper in `home.packages`, every secret in HM `sops.secrets`, `mcpEnv` non-empty, wrapper exports exactly the `mcpEnv` keys and contains no `$(cat`, `/run/secrets` or declared secret path |
| mcp-nas-launchers | home fake host: `claude-mcp-context7` and `claude-mcp-github` in `home.packages`; each script reads its HM sops path (`.../.config/sops-nix/...`, equal to `sops.secrets.<name>.path`), has no `/run/secrets` or `--api-key`, and its `exec` line carries neither `$(cat` nor the secret path; the github header is the literal `Authorization:${AUTH_HEADER}`; controls: dropping the context7 secret drops exactly its launcher, and the integrated NixOS home of the nixos fake host has no `claude-mcp-*` (home-only gate) |
| school-claude-secrets | nixos fake host: in `specialisation.school.configuration` every `claude-code-personal.mcpSecrets` entry (13) plus `cf_account_id` and `cf_api_token` is declared with owner = the school user (`constants.user` of the spec, differs from the base user), path `/run/secrets/<name>`, the common yaml, and its key exists in that yaml; `github_general_ssh_key/pub` and `hevy_api_key` are absent from the spec; nothing in the spec is owned by the base user; control: the base declares the same names owned by the base user |
| cache-token-secrets | cachix/attic `authTokenPath` basename is a declared secret at that path and in its yaml; attic key starts with `<cacheName>:`; cachix key with `<name>.cachix.org-`; `netrc-file` is the `attic-netrc` template embedding the attic placeholder |
| attic-assertion-bites | control: pointing the token at an undeclared secret makes the attic assertion fail |
| github-pat-include | source lint: `system.nix` of desktop, laptop and Mac `!include`s the PAT secret path, the NixOS two also import `templates/krit/sops/service-wiring.nix`; PAT key in the common yaml |
| control-host-source-lint-bites | a synthetic host source lacking both is reported twice |
| host-sources-token-paths | every `authTokenPath` literal in the three hosts' `default.nix` is `/run/secrets/<key of the common yaml>`, and at least one exists |
| github-pat-mode-consistent | PAT secret owner is the main user and mode `0400` on the NixOS and darwin fake hosts alike |
| yaml-key-lookup-bites | control: key scanner finds a known key, rejects a bogus one |
| sopsfiles-and-keys | on the fake hosts, every declared secret of the base config AND of every `specialisation.<name>.configuration` (read as `(sp.config or sp).sops.secrets`) has an existing sopsFile (spec secrets fall back to the spec's `defaultSopsFile`) that contains its key (`key` option or the secret name); a spec secret missing from the yaml (e.g. `rclone_school_onedrive_conf`) fails the sops manifest at build time |
| real-hosts-sopsfiles-and-keys | the same walk over nixos-desktop, nixos-laptop and Krits-MacBook-Pro (their own declared secrets exist in their yaml) |
| sopsfiles-spec-walk-bites | control on the nixos fake host: the spec walk examines `school_ssh_key`, `school_ssh_pub` and `rclone_school_onedrive_conf` (so it is not vacuous), the unmutated host is clean, and a mutated host whose school spec adds one secret with a key absent from its yaml and one with a nonexistent sopsFile reports both |
| davfs-secrets-template | nixos fake host: template `root`, `0600`, both opencloud placeholders |
| nas-wiring-nixos | nixos fake host (some consumers on, some off): each NAS consumer module (sshfs, smb, desktop/laptop borg) declares its own secret: for every ENABLED consumer the path option equals `sops.secrets.<name>.path` and `/run/secrets/<name>`; a DISABLED consumer's path option stays empty and a consumer-owned secret that no enabled consumer needs is absent; a host with no consumer enabled passes; when `opencloud-mount` is enabled its `secretsFile` is the `davfs-secrets` template path; tailscale `authKeyFile` is `/run/secrets/tailscale_key`; the `nicol-nas-tailnet` knownHosts pin (module `nas-identity.nix`) equals `krit.services.nas.hostKey` and covers `host` and `tailnetIp` |
| nas-wiring-fixture | minimal fixture with sshfs, smb and desktop/laptop borg all on: every consumer's path option equals its declared secret path and `/run/secrets/<name>`, all four really enabled; controls: a mis-wired `sshfs.identityFile` is reported, and the fixture without consumers reports nothing |
| nas-secret-ownership-bites | control on the minimal fixture: with `sshfs.enable` off (default) `nas_ssh_key` is not declared and `identityFile` is empty; on it is declared and wired to `/run/secrets/nas_ssh_key` (the wiring template no longer sets it) |
| nas-secrets-darwin | darwin fake host: each enabled Darwin NAS module has its secrets declared and in their yaml |
| thunderbird-forced | fake-account thunderbird on the minimal fixture and on the darwin fake host: template path per platform, owner user, secret owners/sopsFile/yaml keys, at most one primary; control: the thunderbird-less fixture has no `tb-user-js` template and none of the secrets |
| thunderbird-profile-dirs | fake-account thunderbird on (nixos fixture / darwin fake host): NixOS `thunderbirdProfileDirs` script runs `install -d -o <user> -g <group> -m 0700` on `~/.thunderbird` and `~/.thunderbird/default` and depends on `users`/`groups`; darwin `preActivation` does `mkdir -p` of the profile dir and `chown <user>:staff` / `chmod 0700` of `Library/Thunderbird`, `/Profiles`, `/Profiles/default`; control: with thunderbird off the script / Thunderbird lines are absent |
| ssh-key-paths | github key + pub secrets under `<home>/.ssh/id_github*` per platform in the base config; the school key + pub secrets are read from `specialisation.school.configuration` on NixOS (Darwin unchanged: base config) and must sit under the SCHOOL user's home (`/home/<spec constants.user>/.ssh/id_school*`, owned by that user, which must differ from the base user so the path check is not vacuous) and be ABSENT from the base config and the guest and secure-travel specialisations (non-vacuous: those specialisations must exist) |
| personal-secrets-option | minimal fixture with `commonSopsSecrets` on: controls: with the default `personalSecrets = true` the github ssh key/pub and `hevy_api_key` are declared and the github PAT, attic and cachix tokens are owned by the user; with `personalSecrets = false` none of the three personal secrets is declared, the three tokens are owned by `root`, no secret is owned by the user or placed under `/home/<user>/`, and the non-personal `tailscale_key` is still declared |
