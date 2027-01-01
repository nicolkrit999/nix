# Pin inventory (authoritative)

Line numbers drift; match by name. Hash form: SRI (`sha256-...`) everywhere unless the file already uses another form for a non-version asset. Batch ids: A..O (O only when the user asks for dev environments).

## INCLUDED (routine, bump to latest)

### A - Flatpak Craft bundles (storytold/<name>)
- `users/krit/nixos/services/flatpak-common.nix` (shared by desktop and laptop): 17 `craftBundle name version hash` entries: anicraft, cadcraft, craft-anything, deckcraft, designcraft, effectcraft, figcraft, filmcraft, gridcraft, lightcraft, materialcraft, pdfcraft, photocraft, soundcraft, texturecraft, vectorcraft, wordcraft.
- Source: GitHub releases of `storytold/<name>`; asset `<name>-<ver>-linux-x86_64.flatpak`; hash = SRI of that file (release `SHA256SUMS.txt`, convert).
- Also `flatpakBundle` entry for community app NoteCraft (`AlienTechSoftware/notecraft`, appId `com.alientechsoftware.notecraft` - NOT `ai.storyteller.*`, asset `notecraft-<ver>-linux-x86_64.flatpak`, tag `v<ver>`). Its release `SHA256SUMS.txt` has no flatpak lines: take the hash from `nix store prefetch-file --json <url>`. No `overrides` entry (bundle has no network, only xdg-documents); if a bump adds permissions (`strings` the bundle's `[Context]`), report.
- Coupling: both files identical; the per-app `overrides` block is separate, leave it. If a release drops/renames the linux-x86_64 asset, report, do not guess.

### B - AppImages `actual` (actualbudget/actual), `flectar-mail` (flectar/mail) and `rusty-teams` (danieldaeschle/rusty-teams)
- `users/krit/nixos/services/appimages-common.nix` `apps` entries: `version`, `url` (version appears in the tag and the file name), `hash`. `flectar-mail` asset is `flectar-mail-<ver>-linux-x64.AppImage`, tag `v<ver>` (prereleases, e.g. `0.1.0-beta.1`); it is the `mime.mailClient` of both hosts (desktop id `flectar-mail.desktop`, from the wrapper pname). `rusty-teams` asset is `rusty-teams-<ver>-linux-x86_64.AppImage`, tag `v<ver>`; pin the stable release, not nightly. `rusty-teams` is duplicated in `users/krit/nixos/specializations/school.nix` (`myconfig.programs.appimages.apps`): bump both together.

### C - Vicinae Raycast extensions
- `modules/nixos/programs/vicinae.nix` `raycastRev` (default, raycast/extensions main HEAD) + `extraRayCastExtensions` hashes in both host `default.nix` (8 entries each: downloads-manager, gif-search, google-search, google-translate [installName translate], lorem-ipsum, notion, remove-paywall, visual-studio-code-recent-projects [installName visual-studio-code]).
- A rev bump invalidates ALL hashes: recompute each via the fake-hash recipe. An extension missing upstream: report, never silently drop. The `bluetooth` extension stays commented (blocked upstream).
- Both hosts get identical hashes.

### D - headroom (`modules/common/programs/headroom.nix`)
- PyPI `headroom-ai`: `version`, 3 wheel URLs (x86_64 manylinux_2_28, aarch64-linux, aarch64-darwin macosx_11_0_arm64; the `packages/xx/yy/<hash>/` path changes per release), 3 hashes. Source `https://pypi.org/pypi/headroom-ai/json`. If wheel tags change, update the URL file names accordingly. Packaging style (`toPythonApplication`) is a design choice, leave it.

### E - yas (`modules/common/programs/yas.nix`)
- `tmck-code/yet-another-statusline` `rev` + `hash`: latest tag if any, else default-branch HEAD.

### F - agent-reach routine parts (`modules/common/programs/agent-reach.nix`)
- agent-reach (Panniantong/Agent-Reach, `tag = v${version}`): version + hash. The `postPatch` that blanks "Auto-install skill" must still match the new source; if the upstream line is gone (memory: dropped in v1.6.1) remove the postPatch, else keep it.
- PyPI wheels: bilibili-api-python, bilibili-cli, xclienttransaction: version + URL (path hash) + hash.
- Git revs: twitter-cli, rdt-cli (public-clis): latest tag else HEAD; keep `version` equal to the repo's pyproject version.
- opencli (jackwener/opencli, tag): src hash + npmDepsHash; build uses `--ignore-scripts` + manual steps and may break on new versions.
- xiaohongshu-mcp (xpzouying, tag): src hash + vendorHash. Its `postPatch` asserts `browser/browser_version.txt == xiaohongshuBrowserVersion`. If the new tag changes that file, STOP this entry and report (xiaohongshu-browser is EXCLUDED and needs a human).

### G - sddm-pixie (`modules/nixos/services/sddm/sddm-pixie.nix`)
- xCaptaiN09/pixie-sddm `rev` + `sha256`, bump deliberately to latest tag/main HEAD; update the stale `version` string. The file has many `substituteInPlace --replace-fail`: a new rev can break the build, so verify with a REAL build (system toplevel or the derivation). If it breaks, revert this entry and report; never adapt the patches in this skill.

### H - proton-drive CLI (`users/krit/common/programs/cli-programs/proton-cli.nix`)
- `version` + 2 hashes (linux-x64, darwin-arm64) from `https://proton.me/download/drive/cli/<ver>/<plat>/proton-drive`. Darwin hash is prefetch-only. Newest version: `https://proton.me/download/drive/cli/version.json` (see `recipes.md`). When this was recorded the repo was on 0.4.4 and upstream stable was 0.9.0.

### I - yazi plugins (`users/krit/common/programs/file-managers/yazi/yazi.nix`)
- faster-piper.yazi (alberti42): tag + hash (the only hand-pinned yazi plugin; not in nixpkgs/nix-yazi-plugins). ouch, piper, recycle-bin, rich-preview, relative-motions, chmod, full-border, git come from nixpkgs `yaziPlugins` / nix-yazi-plugins (follow flake.lock): NOT pins, do not add them here.
- Update the `# nurl ... <version>` comment above it. faster-piper needs Yazi >= the assertion value in the same file: check the plugin's stated minimum and report if it rose above the packaged yazi. Previewer rules in the same file depend on the plugin CLI: report any breaking change.

### J - ranger plugins (`users/krit/common/programs/file-managers/ranger.nix`)
- ranger-archives (maximtrp), ranger-devicons2 (cdump), ranger_tmux (joouha), ranger_udisk_menu (SL-RU), ranger-fzf-marks (laggardkernel): rev + hash each: latest tag only if it is NEWER than the pinned rev, else HEAD (ranger_tmux and ranger-fzf-marks: newest tag is older than the pinned HEAD, keep HEAD, never downgrade). The embedded `commands.py` imports udisk_menu and fzf-marks (`fzm`): sanity check names still exist.

### K - helium CRX extensions (`users/krit/nixos/programs/gui-programs/helium.nix`)
- 9 Chrome Web Store ids (listed in the file). URL is unversioned; content changes in place. Re-prefetch each, update `hash` only if different. Never change `prodversion=120.0.0.0`.

### L - claude-code wrappers (`users/krit/common/programs/claude-code/claude-code-wrappers.nix`)
- agent-floor (develop212/agent-floor): first `npm view agent-floor`; if published on npm, do NOT bump, report that the pin can be dropped. Otherwise bump `rev` to HEAD + `hash` + `npmDepsHash`.
- officeNodeModules: no hash (`npmDeps = importNpmLock`, reads the lock directly). Bump = run `office-node-update` (or `npm update --package-lock-only --ignore-scripts` in `users/krit/common/programs/claude-code/office-node`) and commit the lock; nothing else to compute. Keep sharp native optional deps and `--ignore-scripts`.

### M - qvh (`modules/nixos/programs/usb-mirror.nix`)
- danielpaulus/quicktime_video_hack: `rev` (no v0.6 tag exists, only v0.5-beta and older; always bump to default-branch HEAD, 2023-05-04 at last check) + `hash` + `vendorHash` (fake-hash recipe; `go.mod` pulls go-ios, gst, glib). Version string `0.6-unstable-<date>` is a label; its date (2021-08-20) does not match the pinned commit date, left as is because changing it changes the derivation name. cgo build needs libusb1/glib/gstreamer; `postInstall` renames the binary to `qvh`.

### N - elite-profiles (`users/krit/nixos/programs/gaming/gaming.nix`)
- ChronoStriker1/decky-eliteforge: `rev` (default-branch HEAD) + `hash` + date in `version`. The two `substituteInPlace --replace-fail` and the packet allowlist in `elite-profiles.py` depend on upstream code: before bumping, diff `py_modules/eliteforge` for new or changed packets sent on open/read (`apply`/`restore` may only write profile pages 0x20-0x2B, never firmware, calibration or name; page layout constants and `write_slot` are relied on); verify with a build and `elite-profiles --help`.

### REPORT-ONLY
- `flake.nix` lanzaboote input tag (currently v1.2.0): say if a newer tag exists, never edit (Secure Boot live on both hosts).

## O - dev environments (only when the user asks)

Root: `templates/krit/dev-environments/`. Not part of a plain "bump pins". Test:
`common-dev-env-templates` (`templates/tests/common/test-dev-env-templates/`): lists
every template, its expected packages and nixpkgs URL, the python shell versions,
the go minor and the java JDKs (`jdk27.home`, `jdk25.home`); its readme repeats them.
The java template has `default` (the newest JDK, bumped) and `jdk25` (deliberately
fixed, a bump never touches it; its upper bound is nvim-java's jdtls), and the
test asserts `jdk27.home` and `jdk25.home`.
All templates have one `default` shell unless noted (python and java have more), and take nixpkgs from
`https://flakehub.com/f/NixOS/nixpkgs/0.1` unless noted. "Unversioned" means the
version comes from nixpkgs through the lock (or the registry rev, without a lock):
nothing to edit.

| Template | Version selectors | Tracked lock | Coupled spots and notes |
|---|---|---|---|
| `language-specific/python` | shells `default` = `"315"`, `py314`, `py313`, `py312` | yes | test pairs, expected packages and pip check; pip filter for 312/315 (workaround, memory `project_devenv_python_pip_filter_workaround`) |
| `language-specific/java` | shells `default` = `latestVersion = 27` (newest JDK, bumped) and `jdk25` = `pinnedVersion = 25` (deliberately fixed, a bump never touches it; upper bound is nvim-java's jdtls); each drives `jdk`, maven, `gradle_9`, lombok | yes | test asserts `jdk27.home` and `jdk25.home`; `gradle_9` must support running on both JDKs; `nodejs`, IDEA unversioned |
| `language-specific/go` | `goVersion = 27` (`go_1_<n>`) | no | test expects `1.27.*` |
| `language-specific/jupyter` | `python314`, `python314Packages` | yes | `pyproject.toml` `python = "^3.14"` |
| `language-specific/c-cpp` | none (`clion`, compilers unversioned) | yes | conan `pythonRelaxDeps` (workaround, memory `project_devenv_conan_dateutil_relax_workaround`) |
| `language-specific/haskell` | none | no | - |
| `language-specific/latex` | none (`texliveFull`) | yes | - |
| `language-specific/nix` | none | yes | `nix-tests` input follows nixpkgs (tested) |
| `language-specific/node` | none (`nodejs` = nixpkgs default, not `nodejs_latest`) | yes | - |
| `language-specific/php` | none | no | - |
| `language-specific/r` | none | no | - |
| `language-specific/rust` | fenix `stable` toolchain (`flakehub` fenix `0.1`) | yes | fenix follows nixpkgs (tested); `cargo-watch` unversioned |
| `language-specific/shell` | none | yes | - |
| `language-specific/swift` | none | no | - |
| `language-specific/typst` | none | yes | typstwriter `pythonRelaxBuildSystem` (workaround, memory `project_devenv_typstwriter_flit_relax_workaround`) |
| `language-combined/cs-notes` | `python314` | yes | pandoc-crossref workaround (memory `project_devenv_pandoc_crossref_broken_workaround`) |
| `language-combined/cs-cheat-sheets` | `python314` | yes | same workaround |
| `language-combined/sql` | `python314` | yes | python env must stay first in `packages` (tested); databases unversioned |
| `language-combined/web-development/fullstack` | `jdk25` labelled "JDK 25 (LTS)", `gradle_9`, `python314`, `mysql84` | yes | `gradle_9` must support running on that JDK (plain `gradle` is 8.x, whose Kotlin DSL fails on JDK 25): verify with a small `build.gradle.kts` build; nixpkgs from `github:nixos/nixpkgs/nixos-unstable` (tested); comment headers carry the versions; `nodejs` unversioned |

`web-development/backend` and `frontend` are empty placeholders (`.gitkeep`).
The `python3xx` sets in jupyter and language-combined move to a newer minor only if
the whole shell evaluates and its python packages are in cache.nixos.org for
`x86_64-linux`.

## GENERATED (after a nixpkgs bump, not a batch)

`modules/common/config/nerd-families.json` (family names, Regular file path and text advance of every Nerd Font, read from the font files of the flake.lock-pinned nixpkgs). Regenerate only when the `nerd-fonts` release in nixpkgs differs from the one in the JSON (`pkgs/data/fonts/nerd-fonts/manifests/release.json`; the `json-matches-manifest` check of `common-host-font` fails then). Never edit it by hand. From the repo root, about 35 minutes (needs fc-scan and `ttx` from fonttools, both in the command):

```sh
nix shell --inputs-from . nixpkgs#python3 nixpkgs#fontconfig nixpkgs#python3Packages.fonttools -c \
  python3 -I modules/common/config/generate-nerd-families.py
```

Fonts are fetched one at a time (about 1.4 GB download in total, largest unpacked 1.2 GB) and only store paths the run itself fetched are deleted. Verify with `run-tests.sh --only common-host-font`.

## EXCLUDED (never touch here)

| Item | Why |
|---|---|
| tgt TDLib 1.8.61 pin (`modules/nixos/programs/tgt.nix`) | workaround, memory project_tgt_tdlib_pin |
| laptop `camera.nix` ipu7 bins/hal/omarchy patches | workaround, camera disabled, upstream issue |
| patchright wheel, mcp-server-linkedin 4.25.1 + `pyMcp1`, xiaohongshu-browser (agent-reach) | agent-reach workarounds (memory project_agent_reach_workarounds) |
| moodle-dl master pin (school.nix) | unreleased upstream, workaround |
| `nixpkgs-stable` | scheduled release bump, memory project_26_11_release_followups |
| auto-cpufreq git+https input, floating branch flake inputs, spotify-adblock input | floating inputs, deliberate fetcher choice |
| `programs.npm` package lists | deliberately unpinned |
| vicinae gcc15 stdenv override | temporary workaround |
| wallpaper URL+sha256 lists (hosts default.nix, home.nix, constants-nixos.nix) | user's own repos, not an upstream version |
| PWA icons (progressive-web-apps.nix), school.nix iCorsi/SUPSI icons | unversioned URLs: refresh only on a hash mismatch, not a bump |
| Ladybird flatpak (`org.ladybird.Ladybird`, remote `ladybird`) in both `hosts/*/flatpak.nix` | real remote, so `update.auto` updates the app: no version to bump. The only pin is the `ladybirdKey` fetchurl hash of `ladybird.flatpakref` (it carries the repo GPG key); it changes only on an upstream key rotation, which needs a manual fingerprint check against ladybird.org/download (expected `9436EDD8A32302AD5B9BC80FD941A9B53C448496`), never a blind rehash |
| any pin whose memory file under `/home/krit/.claude/projects/-home-krit-nix/memory/` is an ACTIVE workaround | belongs to auditing-nix-workarounds |

## Maintenance

New routine pins get added here by `creating-nix-modules` (its "pin registration" step). A new EXCLUDED item is added when a pin is introduced as a workaround.
