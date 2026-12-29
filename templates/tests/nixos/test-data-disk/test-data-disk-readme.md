# test-data-disk

Guards `krit.services.data-disk` (`users/krit/nixos/services/data-disk.nix`), the second btrfs disk mounted at `/mnt/data/games` and `/mnt/data/files`. A missing disk must neither break the boot nor make anything be written to the root filesystem or fail the home backup, and the backup must keep saves while skipping re-downloadable data. It does not test which real host enables the module.

## Run

Via the suite runner (from the repo root): `bash templates/tests/run-tests.sh --only nixos-data-disk`.

From the repo root:

```bash
bash templates/tests/nixos/test-data-disk/check-nixos-data-disk.sh
```

From inside the directory:

```bash
bash check-nixos-data-disk.sh
```

Runtime: about 15 s local warm (one eval, a borg dry-run, no host build), CI group `heavy-a` with cap 4 (`test.conf`). The script pulls `borgbackup` and `jq` with `nix shell` when missing.

## How it works

`01-scenario-data-disk.nix` builds fresh `template-host-minimal` fixtures (`lib/fixture-host.nix`) that turn on only the data disk, plus snapshots or the desktop borg module where a check needs them. The UUIDs are all-zero dummies. The script evaluates the scenario once, then runs the merged `desktop-data` exclude list of the data-disk + borg fixture through a real `borg create --dry-run --list` over a scratch `mnt/data` tree (borg matches `re:` patterns without the leading slash, so only real borg proves the Heroic pattern).

The setup script's runtime behaviour (ownership, subvolume creation) is not run here; it needs a real btrfs filesystem.

## Checks

| Check | Expected |
|-------|----------|
| `check-empty-uuid-asserts` | enabled with `uuid = ""` raises exactly one data-disk assertion (`uuid is empty`) |
| `check-set-uuid-and-disabled-empty-uuid-pass` | no data-disk assertion with a uuid set, or disabled with an empty one |
| `check-both-mounts-share-the-uuid-device` | the only `/mnt/data` mounts are `games` and `files`, both on `/dev/disk/by-uuid/<uuid>`, following the option |
| `check-mounts-are-distinct-btrfs-subvolumes` | btrfs with `subvol=games` / `subvol=files` |
| `check-mounts-are-nofail` | both mounts have `nofail` |
| `check-setup-service-gated-on-both-mountpoints` | `data-disk-setup` has `ConditionPathIsMountPoint` on both, is wanted by and ordered after both mount units only |
| `check-no-tmpfiles-or-activation-on-mount-dirs` | no tmpfiles rule targets a path under `/mnt/data`, no activation script names it |
| `check-home-games-link-never-replaces` | the only tmpfiles rule naming `/mnt/data` is a plain `L` (no `+`) from `~/Games` to `/mnt/data/games/Games` |
| `check-control-tmpfiles-probe-sees-mount-dirs` | a planted `d /mnt/data/games` rule is flagged, a link pointing there is not |
| `check-snapper-configs-with-snapshots` | snapshots on: `games`, `files`, `heroic-prefixes` snapper configs on the right paths, and `ExecStartPost` creates their `.snapshots` |
| `check-no-snapper-without-snapshots` | snapshots off: no snapper config under `/mnt/data`, no `ExecStartPost` |
| `check-no-snapper-without-data-disk` | snapshots on without the module: own configs exist, none under `/mnt/data` |
| `check-borg-sources-include-both-mounts` | with desktop borg: both mounts are sources, `/persist` still is |
| `check-borg-missing-sources-allowed` | `source_directories_must_exist == false` |
| `check-no-borg-config-without-desktop-borg` | the module alone creates no `desktop-data` configuration |
| `check-borg-without-data-disk-untouched` | desktop borg without the module has no `/mnt/data` source or exclude and keeps `source_directories_must_exist` unchanged |
| `check-disabled-has-no-data-mounts` | disabled (uuid set): no `/mnt/data` mounts, while the enabled twin has them |
| `check-disabled-adds-nothing-else` | disabled: no setup service, no tmpfiles rule naming `/mnt/data` |
| `check-borg-keeps-saves-and-prefixes` | dry-run keeps Steam `appmanifest` and `compatdata`, Heroic `Prefixes`, a Lutris game folder, `files` content |
| `check-borg-drops-redownloadables-and-snapshots` | dry-run drops `steamapps/{common,downloading,temp,shadercache,workshop}`, Heroic installs (also `PrefixesOld`) and the `.snapshots` of `games`, `files`, `Prefixes` |
| `check-control-borg-blanket-exclude-is-seen` | a planted blanket `steamapps` exclude drops `compatdata` |
| `check-control-borg-empty-list-drops-nothing` | an empty exclude list drops nothing |
