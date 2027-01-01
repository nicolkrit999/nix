#!/usr/bin/env python3
"""Regenerate nerd-families.json from the font files of the flake.lock-pinned nixpkgs.

Run from the repo root (needs nix, fc-scan and ttx):
  nix shell --inputs-from . nixpkgs#python3 nixpkgs#fontconfig nixpkgs#python3Packages.fonttools -c \
    python3 -I modules/common/config/generate-nerd-families.py

Fonts are fetched one at a time. A store path is deleted only if this run fetched it
(it was not valid before), by its exact name and without forcing: a path that is still
alive is refused by nix and simply kept.
"""

import json
import pathlib
import subprocess
import sys
import xml.etree.ElementTree as ElementTree

HERE = pathlib.Path(__file__).resolve().parent
REPO = HERE.parents[2]
OUTPUT = HERE / "nerd-families.json"

# Family name suffixes of the Nerd Fonts naming scheme, keyed by the JSON field.
SUFFIXES = {"mono": " Nerd Font Mono", "propo": " Nerd Font Propo", "name": " Nerd Font"}


def run(*args):
    return subprocess.run(args, check=True, capture_output=True, text=True).stdout


def nixpkgs_ref():
    lock = json.loads((REPO / "flake.lock").read_text())
    node = lock["nodes"][lock["nodes"][lock["root"]]["inputs"]["nixpkgs"]]["locked"]
    return f"github:{node['owner']}/{node['repo']}/{node['rev']}"


def is_valid(path):
    return subprocess.run(["nix-store", "--check-validity", path], capture_output=True).returncode == 0


def attr_name(cask):
    low = cask.lower()
    return "_" + low if low[0].isdigit() else low


def squash(text):
    return text.replace(" ", "").lower()


# Text the advance width is averaged over; in a monospace font every character gives the same value.
SAMPLE = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 ,:"


def advance(file):
    """Average advance width of SAMPLE, in thousandths of an em."""
    xml = run("ttx", "-q", "-t", "head", "-t", "cmap", "-t", "hmtx", "-o", "-", str(file))
    root = ElementTree.fromstring(xml)
    units = int(root.find("head/unitsPerEm").get("value"))
    glyphs = {}
    for table in root.find("cmap"):
        # variation selector subtables have no "code"
        for entry in table.iterfind("map[@code]"):
            glyphs.setdefault(int(entry.get("code"), 16), entry.get("name"))
    widths = {m.get("name"): int(m.get("width")) for m in root.find("hmtx").iter("mtx")}
    found = [widths[glyphs[ord(c)]] for c in SAMPLE if ord(c) in glyphs]
    # Symbol-only fonts have no text glyphs: one em, the width of an icon.
    return round(1000 * sum(found) / len(found) / units) if found else 1000


def scan(root):
    """Map of family base name to its variants and Regular file."""
    out = run(
        "fc-scan",
        "--format",
        "%{family[0]}\t%{style[0]}\t%{weight}\t%{slant}\t%{width}\t%{file}\n",
        str(root / "share" / "fonts"),
    )
    families = {}
    for line in out.splitlines():
        family, style, weight, slant, width, file = line.split("\t")
        for field, suffix in SUFFIXES.items():
            if family.endswith(suffix):
                base = family[: -len(suffix)]
                break
        else:
            sys.exit(f"family without a Nerd Font suffix: {family!r} in {file}")
        entry = families.setdefault(base, {"names": {}, "files": {}})
        entry["names"][field] = family
        # The "Regular" style, else the closest upright normal-width face (fontconfig weight 80, width 100).
        rank = (
            style != "Regular",
            int(float(slant)) != 0,
            abs(float(width) - 100) if width[:1] != "[" else 0,
            abs(float(weight) - 80) if weight[:1] != "[" else 0,
            not file.endswith(".ttf"),
            len(file),
            file,
        )
        best = entry["files"].get(field)
        if best is None or rank < best[0]:
            entry["files"][field] = (rank, str(pathlib.Path(file).relative_to(root)))
    return families


def describe(root, patched_name, families):
    result = []
    for base in sorted(families):
        names = families[base]["names"]
        files = families[base]["files"]
        field = next(f for f in ("name", "mono", "propo") if f in files)
        # Proportional text is set in the Propo variant wherever there is one.
        measured = files.get("propo", files[field])[1]
        result.append(
            {
                "advance": advance(root / measured),
                "name": names.get("name"),
                "mono": names.get("mono"),
                "propo": names.get("propo"),
                "file": files[field][1],
            }
        )
    bases = sorted(families)
    matching = [i for i, base in enumerate(bases) if squash(base) == squash(patched_name)]
    if len(bases) == 1:
        default = 0
    else:
        default = matching[0] if matching else None
    return {"default": default, "families": result}


def main():
    ref = nixpkgs_ref()
    source = json.loads(run("nix", "flake", "metadata", "--json", ref))["path"]
    manifests = pathlib.Path(source) / "pkgs/data/fonts/nerd-fonts/manifests"
    release = json.loads((manifests / "release.json").read_text())["tag_name"]
    fonts = json.loads((manifests / "fonts.json").read_text())

    result = {}
    for number, font in enumerate(fonts, 1):
        attr = attr_name(font["caskName"])
        installable = f'{ref}#nerd-fonts."{attr}"'
        path = run("nix", "eval", "--raw", installable + ".outPath")
        present_before = is_valid(path)
        state = "was already present, kept"
        try:
            built = run("nix", "build", "--no-link", "--print-out-paths", installable).split()
            if built != [path]:
                sys.exit(f"{attr}: expected {path}, got {built}")
            root = pathlib.Path(path)
            result[attr] = describe(root, font["patchedName"], scan(root))
        finally:
            if not present_before:
                deleted = subprocess.run(["nix", "store", "delete", path], capture_output=True).returncode == 0
                state = "deleted" if deleted else "delete refused, kept"
            print(f"[{number}/{len(fonts)}] {attr}: {state}", flush=True)
        print(f"[{number}/{len(fonts)}] {attr}: {len(result[attr]['families'])} families", flush=True)

    lines = [f"    {json.dumps(attr)}: {json.dumps(result[attr], sort_keys=True)}" for attr in sorted(result)]
    OUTPUT.write_text(
        "{\n" + f'  "version": {json.dumps(release)},\n  "fonts": {{\n' + ",\n".join(lines) + "\n  }\n}\n"
    )


if __name__ == "__main__":
    main()
