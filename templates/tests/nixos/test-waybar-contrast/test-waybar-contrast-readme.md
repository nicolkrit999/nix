# test-waybar-contrast

Checks that the four waybars (`waybar-hyprland`, `waybar-niri`, `waybar-mango`, `waybar-driftwm`, modules under
`modules/nixos/programs/waybar/`) stay readable on extreme base16 themes. The CSS and the bar config
are generated from `config.lib.stylix.colors`, so a scheme whose slots do not fit the fixed
"base05 on base01" assignment shows up here. The assumption: if these four extremes behave, every
scheme in between does too. "Light"/"dark" is stylix **polarity**, not how the colors look.

| Scenario | Polarity | Scheme | Why it is an extreme |
|----------|----------|--------|----------------------|
| `windows-nt-light` | light | Windows NT Light | lightest scheme |
| `unikitty` | light | Unikitty (base00 `#ff7ad3`) | darkest-looking light scheme |
| `ocean` | dark | Ocean (base00 `#224fbc`) | lightest-looking dark scheme |
| `darkviolet` | dark | Dark Violet | darkest scheme |

Palettes are vendored inline in `templates/tests/lib/scheme-{windows-nt-light,unikitty,ocean,darkviolet}.nix`
(MIT, tinted-theming schemes-spec 0.11; only base00-base0F, base24's base10-base17 are not read by
waybar or stylix here). `catppuccin-mocha` is the positive control; `synthetic-flat` is the all-grey edge case.

## Run

```bash
bash templates/tests/run-tests.sh --only nixos-waybar-contrast      # from the repo root
bash check-nixos-waybar-contrast.sh                            # from this folder
```

The test is expected to PASS: the waybar styling is contrast-aware (`modules/nixos/programs/waybar/contrast-lib.nix`).
Text falls back to black/white when no theme slot reaches 4.5:1, and accents are tinted toward black or
white until they reach 3:1. A red result is a finding about the waybar styling. Do not loosen the thresholds.

## How it works

1. `01-scenario-waybar-contrast.nix` builds one from-scratch fixture host per scheme
   (`template-host-minimal` plus hyprland, niri, mango and driftwm and their waybars on) that overrides `stylix.base16Scheme` and `stylix.polarity` (system and home-manager
   side) with `mkForce` and an inline attrset (no IFD, no store reads). It emits the generated
   `style.css` and bar config text for each WM plus the palette.
2. `contrast.py` does the CSS work in Python:
   - resolves `@define-color`, builds a small GTK-like cascade (selector matching with descendant /
     child combinators, `#id`, `.class`, `:hover`, `:not()`, specificity then source order) over a
     waybar node chain (`window#waybar > box > box.modules-* > widget > module`), so
     `#workspaces button.active label`, `#custom-control-center.critical`, `tooltip label` etc.
     resolve like in the real stylesheet;
   - derives the elements from the bar config (every module listed in `modules-left/center/right`),
     expanding workspace states (default, hover, active, active+hover, urgent, focused), coffee states (`off`, `active`: the pill is always shown, both classes and both icon spans, the
     `base0F` cup and the `base08` struck cup from `exec`, are checked) and control center states (`normal`, `airplane`, `low`, `critical`: the matching `format-icons` span each; `low` also needs an inset
     ring >= 3:1 on the pill and `critical` a `base08` fill), and performance levels (`normal`, `hot`: the matching `format-icons` span each, a `base01` pill and a `@base05` hover hairline). The status colours of its tooltip numbers (`--color-*` of the exec, shaded by `metrics.py`) are judged as text on the tooltip. The performance pill renders only its icon span, so no CSS text row is judged for it while the icon is fully wrapped in a colored span. The control center renders `{icon}{text}`: the text is the battery percentage, coloured by CSS outside the icon span, so every state gets a text row (on the `base08` fill for `critical`);
   - for each element checks the cascaded foreground against the effective background (nearest
     opaque `background-color` up the chain) as **text, >= 4.5:1**, and every pango
     `<span color=..>` in `format*`, `exec`, `rewrite` and `tooltip-format*` strings as an
     **icon/accent, >= 3:1** (spans with their own `background=` use it). Mango's tag line is a shell/awk script, so its
     `-v active_bg/active_fg/active_ring/occupied/empty` colors are parsed out (the active tag underline is judged as an accent, >= 3:1 on the active fill) (a parse failure is a FAIL);
   - translucent backgrounds are composited over white and over black and the worse ratio is used;
   - an element with no opaque background (drawn on the wallpaper) is a `WARN` line, not a failure
     (none exist today: every module has a `base01` pill; invisible `opacity: 0` nodes are skipped).
     The wallpaper is a single constant, not picked per theme or polarity.
   - the panel paints its `.panel` / `.tile` surfaces in code, not CSS. Which entry of `colors` in
     `control-center.json` goes behind the panel, a tile, an armed tile and the focus ring is parsed out of the
     paint calls in `control-center.py` (parse failure is a FAIL), and text is judged on that colour plus any
     CSS background drawn above it: heading on the panel, title / value / icon on a tile (normal, hover, battery
     row) and on an armed tile, every `base0X` accent and the focus ring on a tile, and the hover tooltip on its
     own CSS background. `control-center.css` and `control-center.py` (sources, `CC_CSS` / `CC_SRC` override the
     paths) are scanned for hardcoded colours.
3. Output: one line per scheme x WM x element, then a `PASS/FAIL/WARN` matrix.

Modelling assumptions (waybar internals, not verifiable statically): `hyprland|niri/workspaces` and
`hyprland|niri/window` are `box` nodes, every other module is a `label` that also draws its own
background; workspace text is the `label` inside `button`.

## Checks

| Check | Expected |
|-------|----------|
| text contrast (workspace states, clock, window, wifi, pulseaudio, coffee states, control center battery percentage in every state, notification, tags, tooltip) | >= 4.5:1 for every scenario and the mocha control |
| span / icon accent contrast (including each `custom/control-center` state icon in `format-icons`) | >= 3:1 |
| `custom/performance` pill in each level (`common-tail.css` selectors) | `base01` background; a `@base05` hairline on hover that differs from the resting shadow |
| `cffi/shelf` pill (`common-tail.css` selectors) | `base01` background; a `@base05` hairline on hover that differs from the resting shadow |
| file shelf popup: title, dim text, buttons, drag handle, row name, type count in a row, selected row name | >= 4.5:1 on the painted panel plus CSS backgrounds (`shelf.css` + `shelf.json`) |
| file shelf popup: row icons; pin glyph (pinned, pinned hovered, unpinned hovered; plain and selected row) | >= 3:1 on what is drawn behind it |
| file shelf popup pin fill, same six states | equals `@ring_warn`; >= 3:1 against an unselected row (`base01`); against a selected row (`base0D`) the ratio is only noted on the line |
| no hardcoded colour in `shelf.css` / `shelf.py`; panel paint call in `shelf.py` | palette references only; parsable |
| `custom/control-center.low` ring | inset ring, >= 3:1 on the pill |
| `custom/control-center.critical` fill | equals `base08` |
| control center percentage (`normal`, `airplane`, `low`, `critical`) | a text row, >= 4.5:1, exists for each state on each WM |
| panel heading on the painted panel | >= 4.5:1 |
| tile title / value / icon (normal, hover, battery, confirm, confirm+hover) on the painted fill | >= 4.5:1 |
| panel tooltip text | opaque CSS background, >= 4.5:1 |
| `colors.panel/tile/line/alarm` in `control-center.json`; `colors.ring` | `base00` / `base01` / `base05` / `base08`; equals `@ring_visible` |
| panel accent icons (every `colors.base0X`) and focus ring | >= 3:1 on a tile |
| no hardcoded colour in `control-center.css` / `control-center.py` | palette references only |
| paint calls in `control-center.py` | parsable, armed tile drops the icon accent |
| unread and do-not-disturb icons of `custom/notification` (`--arg on` / `--arg dnd`) | both judged for each WM |
| low ring, critical pill, performance `hot` icon and pill, coffee `off`, the panel confirm tile and tooltip are judged | present for each WM |
| `@define-color baseXX` equals the scheme palette | override really reached the generated CSS |
| `stylix.polarity` (system and home-manager) equals the scenario polarity | override took effect |
| each WM yields >= 12 elements from >= 5 modules | extraction is not vacuous |

Edge scenario (fixture host):

| Scenario | Expected |
|----------|----------|
| `synthetic-flat` (all 16 slots `#777777`, zero usable theme slots) | 0 FAIL on all four WMs, and every passing text element resolved to `#000000`/`#ffffff` (proves the fallback ran, not a vacuous pass) |

Checker controls (synthetic CSS + bar config fed through `analyse()`, the same cascade/extraction path as the real scenarios, no real config involved):

| Control | Expected |
|---------|----------|
| text fg == bg | FAIL |
| span fg == bg | FAIL |
| text at 4.4:1 / 4.6:1 | FAIL / PASS |
| span at 2.9:1 / 3.1:1 | FAIL / PASS |
| span at 4.4:1 | PASS (icon threshold is 3:1, not 4.5) |
| do-not-disturb icon equal to its pill | FAIL |
| both notification spans found; an unjudged do-not-disturb span | accepted; reported |
| control center icon span at 1:1 / 21:1 | FAIL / PASS |
| good performance pill; hot icon at 1:1; pill or hover selector missing | no FAIL; FAIL on exactly the affected rows |
| low ring at 1:1 / 21:1 | FAIL / PASS |
| critical pill without / with the `base08` fill | FAIL / PASS |
| control center percentage beside a spanned icon | a passing text row in all four states |
| percentage equal to its pill, or at 4.4:1 | FAIL in `normal`, `airplane`, `low` |
| critical percentage left in the pill text colour | FAIL on the fill |
| all percentages judged / format without `{text}` | none reported unjudged / all four reported |
| format `{icon}` with a spanned / bare critical glyph | no CSS text row / text row FAIL |
| good synthetic pin (its label drops the selected row background); no fill rule; fill only when pinned; glyph in the fill colour; row in the fill colour | no FAIL; FAIL on the pin rows / the hovered unpinned pin / the glyph rows / the unselected fill rows |
| good synthetic panel; accent equal to the tile; confirm text equal to its fill | no FAIL; FAIL on exactly the affected rows |
| good synthetic shelf popup; text equal to the panel or the panel painted in the text colour; selected text equal to the panel; row background in the text colour | no FAIL; FAIL on all / all / the selected / the row elements |
| heading equal to the panel; panel or tile painted in the text colour; CSS background over a value | FAIL on exactly the affected rows |
| tooltip text equal to its background; no tooltip background; focus ring equal to the tile | FAIL on exactly the affected rows |
| hardcoded hex, named colour, `rgba()` or `@define-color` in the sources; palette references | caught; accepted |

Other controls:

| Control | Expected |
|---------|----------|
| `catppuccin-mocha` through the same pipeline | 0 FAIL |
| ratio black/white = 21, equal colors = 1 | math is right |
| translucent black bg + white fg | worst-case (over white) backdrop fails 4.5 |
| no opaque background | `WARN`, not PASS |
| cascade unit cases (id > class > `*`, `:hover`, `:not()`, later rule wins) | selector engine is right |
