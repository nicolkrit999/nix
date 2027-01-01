# test-waybar-shelf

The Waybar file shelf (`modules/nixos/programs/waybar/shelf/`): the list logic of `shelf.py`, its command line, the
names it shares with `shelf.c`, and that both build. The bar wiring is in `test-waybar-configs`, the one-popup rules
in its `panel_checks.py`, colours in `test-waybar-contrast`.

## Run

```bash
bash templates/tests/run-tests.sh --only nixos-waybar-shelf      # from the repo root
bash check-nixos-waybar-shelf.sh                                 # from this folder
```

## How it works

1. `01-scenario-waybar-shelf.nix` takes a fixture host with Hyprland and its waybar and returns the derivations of the
   `waybar-shelf` popup and the `libwaybar-shelf.so` module named by the generated bar config. Both are built.
2. `shelf_checks.py` imports `shelf.py` (stdlib only above `panel`), keeps every list under its own `XDG_STATE_HOME`,
   stubs `wl-paste`, and runs the CLI as processes. `SHELF_DIR` points it at another copy of the sources.

The popup widgets and drag and drop need a compositor and are tested by hand.

## Checks

| Check | Expected |
|-------|----------|
| file URIs | spaces, `#`, `%`, `?`, quotes, newlines, non-ASCII and non-UTF-8 names round trip as ASCII URIs; label stays printable; CRLF and trailing slash ignored; non-file and relative URIs refused |
| add order and dedupe | one drop sorted by name, later drops on top, a held file moves to the top once and keeps its pin, folders marked |
| discard and restore | drag out and Clear keep pinned, the row button does not; restore is unpinned and never duplicates; originals untouched |
| undo | a drag-out records what it removed (not pinned), Clear and ✕ do not; undo restores exactly those; the next drag-out replaces it; files back on the shelf or expired drop out; `dragged` saves it; forgetting keeps the removal; a list saved without the key loads |
| pruning | removed entries go after 7 days and beyond the newest 500; held files never |
| `items.json` | missing gives empty; mode 0700, no temp file; unparsable or wrongly shaped is renamed to `items.bad` |
| categories and filter | by extension, folders first; types held in fixed order with counts; filter remembered unless its type is gone or files arrived |
| selection | click, Ctrl, Shift and both; Drag/Clear act on selection else all shown; labels; CRLF uri list |
| paste | only `file://` lines of `text/uri-list`; failing, missing or hanging `wl-paste` gives nothing |
| CLI | `add` and `dragged`; usage errors exit 2 |
| concurrent writers | a writer waits for the lock; 40 parallel adds all stay |
| `shelf.c` against `shelf.py` | same own-drag mime type, state directory, list file, monitor file and command names |
| built packages | the module compiles with `-Werror`, loads, exports ABI 2; the installed command adds files; wrapper sets `SHELF_SURFACE` and `CC_LAYER_SHELL`; its python has `gi` and `cairo` |
