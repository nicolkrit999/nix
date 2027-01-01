# test-host-font-built

No consumer may end up with a missing font. The built configs of several host fonts are scanned, and every
family name, TTF path and drawn glyph is checked with `fc-scan` against the font packages that same config
installs. The option's resolution, warnings and assertions are in `common-host-font`.

## Run

```bash
bash templates/tests/run-tests.sh --only nixos-host-font-built    # from the repo root
bash check-nixos-host-font-built.sh                               # from this folder
```

## How it works

- `01-scenario-host-font-built.nix` turns the font consumers on (four waybars, swaync, hyprlock, walker,
  vicinae, zathura, kitty, alacritty, fastfetch, lazygit, starship, sensor panel, stylix targets) on the
  minimal fixture host, once per variant: unset, `fira-code` with catppuccin, a `meslo-lg` family, `ubuntu`
  (no Mono variant), `fira-code` with `mono = "hack"`, `comic-shanns-mono` and the pixel font
  `proggy-clean-tt`. It reads every home-manager file (not unit files or theme assets), the dconf settings,
  the sensor panel wrapper and the catppuccin lock theme, and follows the scripts the bar, notification,
  lock screen and sensor panel configs run (bar popups and `metrics.py` included).
- `standalone-home-*` is the `krit@template-host-minimal` home configuration with the same modules: only
  the fonts of `home.packages` count. `darwin-*` is the darwin fixture with fastfetch, lazygit and starship,
  evaluated only; its icons are checked against the Linux build of the same font packages.
- Glyphs are literal characters and escapes (`\uXXXX`, `\U........`, `&#x..;`, `chr(0x..)`). lazygit draws
  icons from its own table, read from its source for the `nerdFontsVersion` of the built config.
- A further `fira-code` host enables the school and entertainment specialisations; their configs (school has its
  own user) get `names-installed-by-home`, `font-files-exist` and `no-fallback-left`.
- `assert_built.py` runs in one derivation over those texts and font packages. It needs only the font
  packages and the generated scripts, no system build.
- Names are checked against the fonts of `home.packages` alone, so the result also holds for a standalone
  home. Vicinae's settings are baked into its package and are read from the evaluated settings instead.
- Alacritty's stylix target is off in the fixture: stylix and the alacritty module both set `font.size`.
- Not covered: glyphs that arrive at run time (notification bodies, window titles, weather, file names),
  text fallbacks on macOS, nix-darwin builds (names are checked by `common-host-font`), the guest and safe-mode specialisations (they do not evaluate on the
  minimal fixture host: `stylix.enable` declared twice) and ryoku, caelestia,
  cosmic, KDE and the SDDM themes, which keep their own font.

## Checks

Each check runs per variant (`<variant>/<check>`); the `spec-school` and `spec-entertainment` variants run only
`names-installed-by-home`, `font-files-exist` and `no-fallback-left`, the `darwin-*` variants only
`icons-in-chosen-font` and `lazygit-glyphs`, and the `standalone-home-*` variants have no
`drawing-scripts-scanned` or `panel-glyphs-in-ttf` (no sensor panel).

| Check | Expected |
|-------|----------|
| `names-installed-by-home` | every `... Nerd Font` family named in the configs is in a font package of `home.packages` |
| `consumers-name-the-font` | each consumer file exists and names the chosen family (bars, popups, swaync, hyprlock, gtk, dconf: Propo; walker, vicinae, zathura, kitty, alacritty: plain; `font.json`: mono, explicit font only) |
| `font-files-exist` | every referenced TTF/OTF path exists, the sensor panel's from the chosen font |
| `glyphs-covered` | every non-ASCII glyph of bars, popups, swaync, walker, hyprlock, their scripts, fastfetch and starship is in an installed font |
| `icons-in-chosen-font` | every private-use (icon) glyph of those is in the chosen font packages themselves |
| `panel-glyphs-in-ttf` | every non-ASCII glyph of the sensor panel's built scripts is in its one TTF (PIL has no fallback) |
| `lazygit-glyphs` | every icon lazygit draws for its configured Nerd Fonts version is in the chosen font, its other symbols in an installed font |
| `drawing-scripts-scanned` | every `.py` of waybar and the sensor panel is among the scanned texts, so its glyphs are checked |
| `no-fallback-left` | explicit font: no file mentions JetBrains |
| `control/fallback-is-detected` | unset variant: the JetBrains references are found |
| `control/missing-name-detected` | a planted unknown family is reported |
| `control/missing-glyph-detected` | an unassigned code point is reported as uncovered |
| `control/escaped-glyph-detected` | escaped code points are collected |
| `control/lazygit-old-icons-detected` | the Nerd Fonts 2 icons removed in version 3 are reported |
