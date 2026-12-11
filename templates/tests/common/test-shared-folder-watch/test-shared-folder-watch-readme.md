# test-shared-folder-watch

Runtime test of `modules/nixos/services/shared-folder-watch.py`, the inotify watcher that keeps a shared folder group-readable/writable. The script needs no NixOS (python3 + Linux inotify), so nothing is evaluated: the test imports the real file and runs it against scratch directories under `mktemp`, using the caller's own gid as the target group. A broken fix rule leaves files unreadable for the group, or follows a symlink and changes a file outside the folder.

## Run

From the repo root:

```bash
bash templates/tests/run-tests.sh --only common-shared-folder-watch
```

From this folder:

```bash
bash check-common-shared-folder-watch.sh
```

## How it works

`check-common-shared-folder-watch.sh` runs `02-watcher-checks.py` (`python3 -I`), which loads the script with importlib, drives `Watcher` (`start`/`wait_idle`/`stop`, `handle_event`, `visits`/`changes`/`limited`) and prints one `PASS|FAIL<TAB>name<TAB>detail` row per check. The shell wrapper turns the rows into the usual report. Every scenario runs in its own scratch dir, removed at the end. A scenario that raises becomes a FAIL row.

## Checks

| Check | Expected |
|-------|----------|
| watcher goes idle after the initial scan | `wait_idle` returns true |
| initial scan repairs a pre-existing 0600 file | mode 0660 |
| odd filenames (space, newline, tab, non-ASCII, leading dash) | all end 0660 |
| symlink to an outside file | outside file mode unchanged (0600), link intact |
| symlink created while running | outside file still untouched, a sibling file is fixed |
| control: stopped watcher | a new 0600 file stays 0600 (the test can see "not fixed") |
| dir rename with children | file created in a child after the rename is fixed |
| overflow fallback | after `handle_event(-1, IN_Q_OVERFLOW)` a chmod'd file is repaired |
| burst of 3000 small files | all 0660 |
| burst visits | `3000 <= visits < 9000` (O(changed paths), not files x bursts) |
| ENOSPC fallback (`max_watches=2`, `rescan_interval=0.5`) | `limited` true, deep file repaired |
| control: no `max_watches` | `limited` stays false |
| exec bits | owner-exec file gains g+x (0770); other-exec file has g+x; plain files get g+rw only (0660/0664) |
| directories | setgid dir becomes 02770; non-setgid dir 0770 without setgid |
| CLI smoke (`ROOT GROUP --gid N`) | pre-existing and new file fixed within seconds, SIGTERM exits 0, no traceback |
