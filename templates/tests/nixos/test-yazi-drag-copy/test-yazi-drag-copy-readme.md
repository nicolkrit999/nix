# test-yazi-drag-copy

Yazi drag and drop and the menu's Copy / Paste: multi-file openers, the `yazi-copy` helper, the drop zones (the
patched `relative-motions` plugin and the `Dnd` overrides of `init.lua`) and the `smart-escape` plugin.

## Run

```bash
bash templates/tests/run-tests.sh --only nixos-yazi-drag-copy      # from the repo root
bash check-nixos-yazi-drag-copy.sh                                 # from this folder
```

## How it works

1. `01-scenario-yazi-drag-copy.nix` enables only `krit.programs.yazi` on the fixture host and returns the openers,
   the `<Esc>` binding, the generated `init.lua` and the derivations of `yazi-copy`, both plugins, the upstream
   `relative-motions` and yazi's source. Those are built or fetched.
2. The check script runs the shipped `yazi-copy` with stubbed `wl-copy` and `ya`.
3. `zones.lua` loads yazi's preset `dnd.lua` with a stub `ui`, then the generated `init.lua` on top.
4. `escape.lua` runs the built plugin with a stub `cx` and `ya.emit`.

Real drag and drop needs a terminal and a compositor and is tested by hand.

## Checks

| Check | Expected |
|-------|----------|
| copy and paste openers | one entry each with a spread `%s` (yazi runs an opener per file without it); the old strings are rejected |
| copy opener and rules | linux only, orphan; offered by the open rules |
| paste | `ya emit paste` once |
| `yazi-copy` | builds; own PATH has `realpath`, `jq`, `wl-copy`; one CRLF `text/uri-list` URI per file, odd names percent-encoded; one `ya emit yank`, also when `wl-copy` fails or nothing is left; missing paths skipped |
| `relative-motions` | the configured build draws `Dnd` in `Current.redraw`; control: upstream still does not (if it does, drop the patch) |
| yazi's `current.lua` | still draws `Dnd:new(self._area):redraw()` |
| drop zones | two equal halves (copy on top), one full zone for a single operation; nothing outside a drop; block letters centred with a margin, plain text under 28x5; hovered zone highlighted |
| `<Esc>` | runs `smart-escape`: in visual mode only `escape --visual`, else unyank, clear selection, escape |
