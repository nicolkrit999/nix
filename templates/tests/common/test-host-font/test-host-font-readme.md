# test-host-font

The host Nerd Font option (`myconfig.constants.font`, resolved in `modules/common/config/fonts.nix`):
what each form of the option gives on NixOS, nix-darwin and standalone home-manager, that the generated
family list (`nerd-families.json`) matches the locked nixpkgs, that its generator cannot delete anything
it did not fetch, and that no module names the fallback font by hand. The built files that use the font
are checked by `nixos-host-font-built`.

## Run

```bash
bash templates/tests/run-tests.sh --only common-host-font    # from the repo root
bash check-common-host-font.sh                               # from this folder
```

## How it works

- `01-scenario-host-font.nix` builds three fixtures from scratch (NixOS, home-manager, and the shared darwin
  fixture), each with only the constants and font modules (darwin also stylix), then sets the font per case;
  the `no-definition-*` checks evaluate the fixtures untouched.
  Expected names are read from `nerd-families.json`, casks and release from the nixpkgs manifests. Nothing is
  downloaded or built.
- home-manager aborts the evaluation on a failed assertion, so those cases are probes: the script expects the
  evaluation to fail with the message, and a valid font must evaluate.
- `assert_static.py` reads the sources. The hardcoded-name and generator checks run themselves against planted
  or mutated text and fail if it is not detected.

## Checks

| Check | Expected |
|-------|----------|
| `no-definition-nixos` / `-home` / `-darwin` | a fixture that never mentions `font` equals explicit `null`: names, packages, TTF path, casks, advances, warnings, assertions, no `font.json`, and the same home and system derivation paths (controls: the option still has its default priority, and `fira-code` changes those paths) |
| `no-main-nixos` / `-home` / `-darwin` | `{ mono }`, `{ propo }` and `{ }` without `main`: fallback as main, the chosen variant used and installed, `font.json` following, the "main is not set" warning (plus the another-family one for a variant), no assertion (control: `main` set to the fallback gives no warning) |
| `unset-is-fallback` | explicit `null`: fallback names, no extra packages, no `host-font/font.json`, no warning or assertion |
| `explicit-fallback-same-as-unset` | same names, packages, file, casks and advances as unset; only `font.json` is added |
| `different-font` | names, packages, TTF file, advance, cask and `font.json` follow the chosen font |
| `non-nerd-asserts` | not a Nerd Font: assertion naming the value, the fallback and the choices |
| `mixed-families-warn` | `mono` from another font: used, with a warning, both packages installed |
| `unknown-variant-warns` | unknown `propo` / `mono`: warning with a suggestion, main's own variant, no assertion |
| `missing-variant-warns` | a font without a Mono variant: warning, plain name used |
| `multi-family-without-family-asserts` | multi-family font without a default and no `family`: assertion listing the families |
| `multi-family-with-family` | names and file of the chosen family, no warning |
| `unknown-family` | unknown `family`: warning and default family; assertion when there is no default |
| `home-standalone` | standalone home: `font.json`, packages and warnings surface |
| `home-probe-control` | a valid font evaluates in the standalone home fixture |
| `home-non-nerd-asserts` | standalone home: evaluation fails with the not-a-Nerd-Font message |
| `home-multi-family-asserts` | standalone home: evaluation fails with the several-families message |
| `darwin` | warnings, assertions, `font.json` and stylix font names follow the choice on nix-darwin |
| `darwin-consumers` | nix-darwin zathura and kitty configs name the chosen font and no file keeps the fallback (control: unset does) |
| `json-matches-manifest` | `nerd-families.json` has the manifest's release and fonts, each a nixpkgs attribute with sane entries |
| `json-check-control` | a removed font, old release or malformed entry is detected |
| `no-hardcoded-font` | the fallback is named only in its global install and the SDDM themes |
| `mac-casks-follow` | the Mac host's font casks come from `resolvedFont.casks` |
| `generator-safe` | the generator's only delete is `nix store delete <fetched path>`, guarded by "was not present before"; no forced, GC, wildcard or `rm`-like operation |

## When it fails

`json-matches-manifest` after a nixpkgs update: regenerate the list with
`modules/common/config/generate-nerd-families.py` (command in its header, about 35 minutes).
