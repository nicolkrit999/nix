# Per-source recipes

All hashes end as SRI: `nix hash convert --hash-algo sha256 --to sri <base32-or-hex>`. Bare base64 gets the `sha256-` prefix.

## GitHub tag/rev (fetchFromGitHub)
- Latest tag: `gh api repos/<o>/<r>/releases/latest --jq .tag_name` (fallback `gh api repos/<o>/<r>/tags --jq '.[0].name'`). Rev-pinned repos with no tags: `gh api repos/<o>/<r>/commits/HEAD --jq .sha`.
- Hash: `nurl https://github.com/<o>/<r> <tag-or-rev>` (prints a ready fetcher) or `nix-prefetch-url --unpack --type sha256 <archive url>` then convert.
- Keep `tag =` vs `rev =` style as the file has it; update the `# nurl ...` comment if present.

## PyPI wheel (fetchurl, format = "wheel")
- `curl -s https://pypi.org/pypi/<pkg>/json | jq` -> `.info.version`, `.urls[]` (filename, url, `.digests.sha256` hex). Pick the file name matching the wheel tag the file already uses. The `packages/xx/yy/<hash>/` URL segment changes every release: copy the new url verbatim. Convert hex to SRI.

## npm / Go / Cargo derived hashes
- Set the hash to `lib.fakeHash` (or `""`), build the derivation, copy the `got:` value. `npmDepsHash` alternative: `prefetch-npm-deps package-lock.json`. Do it for src hash first, then npmDepsHash/vendorHash.

## Chrome Web Store CRX (helium)
- `nix-prefetch-url --name <id>.crx "<url from fetchCrx>"` then convert; compare with current hash; change only if different.

## Raycast extensions (vicinae)
- New rev: `gh api repos/raycast/extensions/commits/main --jq .sha`. Per extension: set hash to fake, build the vicinae-extension derivation (or the host toplevel) and take the `got:` hash. Do all 9 per host, same values on both hosts.

## Flatpak Craft bundle
- `gh release view v<ver> -R storytold/<name>` / download `SHA256SUMS.txt`, or `nix-prefetch-url --type sha256 <url>`; convert to SRI. Check the `linux-x86_64.flatpak` asset exists.

## proton-drive CLI
- Version discovery (confirmed): `curl -s https://proton.me/download/drive/cli/version.json | jq '.Releases[] | select(.CategoryName=="Stable") | {Version, ReleaseDate}'`. Each release lists `Files[]` with `Url`, `Platform` and `Sha512CheckSum` (sha512 only, not usable as a Nix hash). Take the stable `Version`, then `nix-prefetch-url --type sha256` the `linux-x64` and `darwin-arm64` URLs and convert to SRI (the file also lists linux-x64-musl, arm64, darwin-x64, freebsd and windows builds; the repo uses only the two).
- Optionally cross-check the prefetched file with the listed sha512 (`sha512sum`).
- The README (github.com/ProtonDriveApps/sdk/blob/main/cli/README.md) mentions a `linux/x64-baseline` build for CPUs without AVX2; this repo does not use it. If a user reports `Illegal instruction`, that is the fallback.
- The CLI jumped 0.4.4 -> 0.9.0, so check the release notes for breaking flags before bumping; the module only installs the binary.

## Dev environments (inventory section O)

### Upstream sources (read at run time)
- Python: https://devguide.python.org/versions/ and https://www.python.org/downloads/ (no LTS).
- Java: https://www.oracle.com/java/technologies/java-se-support-roadmap.html and https://openjdk.org/projects/jdk/ (GA and LTS).
- Go: https://go.dev/doc/devel/release (no LTS).
- Node.js: https://github.com/nodejs/release (Current and LTS).
- MySQL: https://dev.mysql.com/doc/refman/8.4/en/mysql-releases.html (LTS and Innovation).
- Rust: https://releases.rs (stable/beta/nightly, no LTS).
- Anything else: the project's own release page.
- Availability: `nix eval --raw github:NixOS/nixpkgs/<root rev>#<attr>.version`. Cached: `nix path-info --store https://cache.nixos.org <outPath>`.

### Verification run
```bash
mkdir -p ~/.cache/devenv-check
run="$(mktemp -d ~/.cache/devenv-check/run.XXXXXX)"
mkdir "$run"/{home,cache,tmp,work}
ls /nix/store | sort > "$run/before"                    # before the first eval
export HOME="$run/home" XDG_CACHE_HOME="$run/cache" XDG_DATA_HOME="$run/home/.local/share" TMPDIR="$run/tmp"
cd "$run/work"                                          # venvs and .direnv land here
# 1. EVERY shell of EVERY template, before entering any:
drv="$(nix eval --raw --no-write-lock-file "path:$tpl#devShells.x86_64-linux.$shell.drvPath")"
nix build --dry-run --no-link "$drv^*"                  # keep the ^* and the quotes
# 2. only the shells without large compiles in their "will be built" list:
nix build --no-link "$drv^*"
nix develop --no-write-lock-file "path:$tpl#$shell" -c <tool> --version
```
- `nix develop` has no `--dry-run` flag (nix 2.34.7), and `nix build --dry-run <drvPath>` without `^*` prints nothing: an empty output there is not "all cached".
- The dry-run shows what would be built, not whether it builds. A small package missing from cache.nixos.org may be one that fails upstream: only the real build tells.
- `$HOME` changes here: build `run` and `$tpl` as absolute paths first.
- Read the dry-run "will be built" list. A compiler, browser, JDK or large library there means stop for that shell and report.
- Use a new empty `work` dir per shell (python and jupyter create `.venv` there).
- No `--profile`, `--out-link`/`result` links or direnv.

### Cleanup
Only paths that are both new and in a tested shell's closure:
```bash
ls /nix/store | sort > "$run/after"
comm -13 "$run/before" "$run/after" | sed 's|^|/nix/store/|' > "$run/new"
for d in "${drvs[@]}"; do nix-store -qR --include-outputs "$d"; done > "$run/closure"
tac "$run/closure" | awk '!seen[$0]++' | grep -Fxf "$run/new" |
  while read -r p; do nix store delete "$p" || true; done   # refused = alive, fine
rm -rf "$run"
```
`drvs` = the drvPaths of the tested shells. `nix store delete` legitimately refuses paths that are still alive (GC roots, other closures, running processes): expected, not a failure, leave them. Never `nix-collect-garbage` or `nix store gc`, never `--ignore-liveness`, never touch anything else under `~/.cache`.

## Verification builds
- Real builds, not dry-runs: `nix build .#nixosConfigurations.<host>.config.system.build.toplevel` (flags from resource-check, `nice -n 19`), or the specific derivation when isolated. Darwin-only hashes (proton darwin) cannot be built here: prefetch only.
