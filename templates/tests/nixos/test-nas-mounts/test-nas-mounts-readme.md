# test-nas-mounts

Eval-only guard for the NAS (cifs, sshfs, davfs), windows-partition and rclone cloud mount definitions on a from-scratch fixture host. No real host is read.

## Run

Via the suite runner (from the repo root): `bash templates/tests/run-tests.sh --only nixos-nas-mounts` (name as shown by `--list`); the direct command is below.

From the repo root:

```bash
bash templates/tests/nixos/test-nas-mounts/check-nixos-nas-mounts.sh
```

From inside the directory:

```bash
bash check-nixos-nas-mounts.sh
```

Eval only. One fixture evaluation with a few `extendModules` controls; the seed check builds the tiny seed script derivation to read its text. Runs in the `nixos-b` CI group (`test.conf`).

## How it works

`01-scenario-nas-mounts.nix` builds one fixture on `template-host-minimal`: smb, opencloud, windows-mount (placeholder partuuid), the four cloud modules, `commonSopsSecrets`, `default-user`, the `school` specialisation and `templates/krit/sops/service-wiring.nix` (the davfs secrets template), with sshfs off. It exposes one string per check (`"ok"` or `"FAIL: ..."`). `check-nixos-nas-mounts.sh` runs `nix eval --json --impure` once, prints a per-check PASS/FAIL list, refuses to pass with fewer than 50 checks and exits non-zero on any failure.

Values are compared against independent sources (sops secret paths, `users.users`, the enabled cloud modules, the opencloud `spaces` list) so no secret or address is hardcoded. Controls: sshfs is disabled on the fixture, so it is checked both disabled (no mount) and enabled via `extendModules`; the windows-mount assertion is proven to fire when `krit.services.windows-mount.partuuid`/`uuid` are forced empty via `extendModules`, and the in-module secret-path assertions (smb `credentialsFile`, sshfs `identityFile`) are proven to fire the same way. The windows UUID is read from that option, not from a map in the test. The `$PATH` sweep covers every home-manager user unit of the base system and of every specialisation, plus system units.

## Checks

### cifs (smb)

| Check | Expected |
|-------|----------|
| smb-mounts-under-user-dir | at least one cifs mount, all under `/mnt/nicol_nas/smb/<user>/` (the exact count is not asserted) |
| smb-single-nas-host / share-names-nonempty | one device host, every device has a non-empty share |
| smb-local-names-unique | local names unique, non-empty, no spaces |
| smb-credentials | `credentials=` equals the `nas-krit-credentials` sops path, non-empty |
| smb-vers, smb-automount | `vers=3.1.1`, `noauto`, `x-systemd.automount`, `_netdev`, `nofail` |
| smb-uid-gid | `uid=` equals `constants.user` (the name) and `gid=` equals `users.users.<user>.group` (the group name, not a numeric gid) |
| smb-fsc-needs-cachefilesd / fsc-used | `fsc` implies cachefilesd enabled; guard that `fsc` is actually used |
| nas-root-tmpfiles / no-looser-rule | `/mnt/nicol_nas` is 0700 owned by the user and the user's primary group, no rule with another mode |
| nas-identity-literals | `krit.services.nas.mountRoot == /mnt/nicol_nas`, `tailnetIp == 100.101.189.91`, cifs devices `//<tailnetIp>/...`, sshfs device `...@<tailnetIp>:/` |

### sshfs, davfs

| Check | Expected |
|-------|----------|
| sshfs-disabled-no-mount | sshfs mount exists only if sshfs is enabled (the fixture has it off) |
| sshfs-no-host-key-bypass | no `StrictHostKeyChecking` option on the sshfs mount (host key pinned in `programs.ssh.knownHosts`) |
| sshfs-when-enabled / identity / same-host-as-smb | `fuse.sshfs`, automount, `IdentityFile=` is the `nas_ssh_key` sops path, same host as smb |
| sshfs-nas-user-sudo-sftp | sshfs device logs in as `krit.services.nas.user` (not root, which the NAS sshd refuses) and `sftp_server=` starts the server through `sudo -n` |
| davfs-count-matches-spaces / paths / automount / device-urls | one davfs mount per space under `/mnt/nicol_nas/webdav/opencloud/`, `noauto` + automount, https devices |
| davfs-secrets-wired / university-0700 | `/etc/davfs2/secrets` sourced from the configured file; University dir 0700 |

### uid pin

| Check | Expected |
|-------|----------|
| user-uid-pinned | `users.users.<user>.uid` is 1000 |
| sshfs-uid-gid | sshfs `uid=`/`gid=` equal the configured uid and the primary group's gid (not literals) |
| windows-uid-gid | ntfs3 `uid=`/`gid=` equal the configured uid and the primary group's gid |
| davfs-uid-gid | davfs `uid=` is the `constants.user` name (cifs is covered by smb-uid-gid) |

### windows

| Check | Expected |
|-------|----------|
| windows-unit-shape | `/mnt/windows` is a systemd ntfs3 mount (what `/run/windows-mount/device`) requiring `windows-mount-prepare.service`, plus an automount; a partuuid or uuid is set |
| windows-no-force-lazy | no `force` option and no fstab `fileSystems."/mnt/windows"` entry (that would use the 90 s device timeout) |
| windows-fast-fail-wiring | mount TimeoutSec 15s, prepare oneshot TimeoutStartSec 30s, PartOf the mount, ExecStop closes the mapping |
| windows-prepare-script | prepare script handles ntfs and BitLocker (`--type bitlk`) and fails with messages for missing device / missing key |
| windows-assertion-passes | no failing windows-mount assertion on the fixture host |
| windows-assertion-fires-on-empty-id | assertion fires when partuuid and uuid are both empty |
| nas-secret-assertions | no `krit.services.nas.*` assertion fails on the fixture host; empty smb `credentialsFile` and empty sshfs `identityFile` each fire exactly one |

### rclone

| Check | Expected |
|-------|----------|
| rclone-enabled-matches-cloud-modules | mount count equals enabled `krit.services.cloud.*` modules |
| rclone-names-unique / fields-nonempty / mountpoints-unique | unique non-empty names, non-empty fields, unique mount points not clashing with fileSystems |
| rclone-units-exist / execstart / execstop / tmpfiles | HM unit per mount; ExecStart passes `--config %S/rclone-mount/<name>.conf` (never the read-only sops configFile), remote and mount point; ExecStop unmounts; tmpfiles rule |
| rclone-config-seed | ExecStartPre is `<seed script> <state conf> <configFile>`; the script copies only when the target is missing (`[ -e "$1" ] \|\| install ...`) |
| rclone-no-network-online-after | no rclone user unit has `After=network-online.target` |
| rclone-assertions-pass-on-fixture / fires-on-duplicate-name / fires-on-empty-field | the module's assertions pass on the fixture host; a duplicated name and an empty remote (via `extendModules`) each fail exactly one `services.rcloneMount` assertion |
| rclone-sops-secret-declared / sops-file-has-key | configFile is a declared `rclone_*` secret owned by the user; its sopsFile exists and contains the key |
| no-literal-PATH-in-hm-units / system-units | no `Environment` entry contains a literal `$PATH` (base and every specialisation) |
| sweep-covers-school-unit | the sweep sees `rclone-mount-school-onedrive` in the school specialisation (each set is read under that configuration's own `constants.user`, so the school user's units are swept too) |

The negative cases are `extendModules` overrides of the fixture (sshfs enabled, empty windows uuid, empty smb/sshfs secret path, duplicate rclone name, empty rclone remote).
