"""Check the built configs of each font variant against the fonts they install. Prints '<id>\t<ok|FAIL: ..>'."""

import json
import os
import re
import subprocess
import sys

NAME = re.compile(
    r"(?<![A-Za-z0-9+])[A-Za-z0-9+]+(?: (?:CE|IIx|LGC|uni11|uni14|11|14))? Nerd Font(?: Mono| Propo)?(?![A-Za-z])"
)
PROSE = {"a", "A", "and", "the", "The", "any", "italic", "requires", "or", "with", "Symbols-only"}
FONT_FILE = re.compile(r"/nix/store/[^\"' :=]+/NerdFonts/[^\"' :]+\.[ot]tf")
STORE = re.compile(r"/nix/store/[a-z0-9]{32}-[A-Za-z0-9+._?=-]+(?:/[A-Za-z0-9+._?=-]+)*")
RESIDUE = re.compile(r"JetBrains ?Mono", re.I)
# Files whose glyphs are drawn on screen
DRAWN = re.compile(r"\.config/(waybar-|swaync|walker|hypr/hyprlock|fastfetch/|starship\.toml)|^lock-theme|^script:")
# Configs whose scripts draw on screen
LAUNCHERS = re.compile(r"\.config/(waybar-|swaync|hypr/hyprlock)|^lock-theme")
# Glyphs written as escapes in Python, shell, JSON or Pango markup
ESCAPE = re.compile(r"\\u([0-9a-fA-F]{4})|\\U([0-9a-fA-F]{8})|&#x([0-9a-fA-F]+);|\bchr\(0x([0-9a-fA-F]+)\)")
# Every consumer that must name the chosen font: (label, file key, which of name/mono/propo)
CONSUMERS = [
    ("font.json mono", r"host-font/font\.json$", "mono"),
    *[(f"waybar-{wm} {f}", rf"/waybar-{wm}/{f}$", "propo")
      for wm in ("hyprland", "niri", "mango", "driftwm")
      for f in ("style\\.css", "control-center\\.css", "calendar\\.css", "config")],
    ("swaync", r"swaync/style\.css$", "propo"),
    ("walker", r"walker/themes/.*style\.css$", "name"),
    ("vicinae", r"vicinae/.*\.json", "name"),
    ("zathura", r"zathura/zathurarc$", "name"),
    ("kitty", r"kitty/kitty\.conf$", "name"),
    ("alacritty", r"alacritty/alacritty\.toml$", "name"),
    ("hyprlock", r"hypr/hyprlock\.conf$|^lock-theme", "propo"),
    ("gtk2", r"\.gtkrc-2\.0$", "propo"),
    ("dconf", r"^dconf$", "propo"),
]


def read(path):
    try:
        if os.path.getsize(path) > 300_000:
            return None
        with open(path, encoding="utf-8") as handle:
            return handle.read()
    except (OSError, UnicodeDecodeError):
        return None


def walk(key, path):
    if os.path.isdir(path):
        for top, _, names in os.walk(path):
            for name in names:
                full = os.path.join(top, name)
                text = read(full)
                if text is not None:
                    yield f"{key}/{os.path.relpath(full, path)}", text
    else:
        text = read(path)
        if text is not None:
            yield key, text


def scripts(texts):
    """Text of the generated scripts and files these configs run or read."""
    found, seen = {}, set()
    queue = list(texts.values())
    while queue:
        for path in STORE.findall(queue.pop()):
            parts = path.split("/")
            root = "/".join(parts[:4])
            related = [path, os.path.join(os.path.dirname(path), f".{os.path.basename(path)}-wrapped")]
            if not os.path.isfile(root):
                if not os.path.isdir(root):
                    continue
                entries = os.listdir(root)
                # a link farm of scripts: the named one imports its siblings
                if entries and all(e.endswith(".py") and os.path.islink(os.path.join(root, e)) for e in entries):
                    related += [os.path.join(root, e) for e in entries]
                elif entries != ["bin"]:
                    continue
            for candidate in related:
                if candidate in seen or not os.path.isfile(candidate):
                    continue
                seen.add(candidate)
                body = read(candidate)
                if body is not None:
                    found[f"script:{candidate}"] = body
                    queue.append(body)
    return found


def fc(fmt, paths):
    if not paths:
        return []
    return subprocess.run(["fc-scan", "--format", fmt, *paths], check=True, capture_output=True, text=True).stdout.splitlines()


def font_dirs(packages):
    return sorted({p + "/share/fonts" for p in packages if os.path.isdir(p + "/share/fonts")})


def families(packages):
    return {n for line in fc("%{family}\n", font_dirs(packages)) for n in line.split(",")}


def charset(paths):
    covered = set()
    for line in fc("%{charset}\n", paths):
        for part in line.split():
            low, _, high = part.partition("-")
            covered.update(range(int(low, 16), int(high or low, 16) + 1))
    return covered


def glyphs(texts):
    codes = set()
    for text in texts:
        codes.update(map(ord, text))
        codes.update(int(next(filter(None, m)), 16) for m in ESCAPE.findall(text))
    return {c for c in codes if 0xA0 <= c <= 0x10FFFF and not 0xD800 <= c <= 0xDFFF and c not in (0x200D, 0xFE0F)}


def lazygit_glyphs(source, version):
    """Icons lazygit draws from its own table, for the nerdFontsVersion of the built config."""
    codes = set()
    icons = os.path.join(source, "pkg/gui/presentation/icons")
    for name in sorted(os.listdir(icons)):
        if not name.endswith(".go") or name.endswith("_test.go"):
            continue
        body = read(os.path.join(icons, name)) or ""
        base, marker, patch = body.partition("func patch")
        codes |= glyphs([base])
        if version == "2":
            codes |= glyphs([marker + patch])
    return codes


def lazygit_bad(source, texts, chosen, installed):
    """installed is None where the system's own text fallbacks cannot be read (darwin)."""
    config = next((t for k, t in texts.items() if k.endswith("lazygit/config.yml")), None)
    if config is None:
        return ["no lazygit config"]
    match = re.search(r"""nerdFontsVersion["']?: *["']?([23])""", config)
    if not match:
        return []
    codes = lazygit_glyphs(source, match.group(1))
    icons = {c for c in codes if c >= 0xE000}
    if len(icons) < 100:
        return [f"only {len(icons)} icons read from the lazygit source"]
    bad = uncovered(icons, chosen)
    if installed is not None:
        bad += uncovered(codes - icons, installed | chosen)
    return [f"nerdFontsVersion {match.group(1)}: {len(bad)} not in the font", *bad] if bad else []


def private_use(code):
    return 0xE000 <= code <= 0xF8FF or code >= 0xF0000


def missing_names(texts, installed):
    bad = []
    for key, text in texts.items():
        for name in NAME.findall(text):
            if name.split(" ")[0] not in PROSE and name not in installed:
                bad.append(f"{name} ({key})")
    return sorted(set(bad))


def uncovered(codes, covered):
    return [f"U+{c:04X}" for c in sorted(codes - covered)]


def report(ident, bad):
    print(f"{ident}\t" + ("ok" if not bad else "FAIL: " + "; ".join(map(str, bad))[:900]))


def main():
    with open(sys.argv[1]) as handle:
        variants = json.load(handle)
    modules, lazygit_source = sys.argv[2], sys.argv[3]
    sources = [
        os.path.join(modules, d, f)
        for d in ("programs/waybar", "services/sensor-panel")
        for f in sorted(os.listdir(os.path.join(modules, d)))
        if f.endswith(".py")
    ]

    for label, v in variants.items():
        texts = dict(v["texts"])
        if v.get("darwin"):
            chosen = charset(font_dirs(v["chosenFonts"]))
            drawn = glyphs(t for k, t in texts.items() if DRAWN.search(k))
            icons = {c for c in drawn if private_use(c)}
            report(f"{label}/icons-in-chosen-font",
                   uncovered(icons, chosen) or ([] if len(icons) >= 5 else [f"only {len(icons)} icons"]))
            report(f"{label}/lazygit-glyphs", lazygit_bad(lazygit_source, texts, chosen, None))
            continue
        for key, path in v["paths"].items():
            texts.update(walk(key, path))
        panel = scripts({"sensor-panel": texts["sensor-panel"]}) if "sensor-panel" in texts else {}
        texts.update(scripts({k: t for k, t in texts.items() if LAUNCHERS.search(k)}))
        texts.update(panel)

        home = families(v["homeFonts"])
        everything = home | families(v["systemFonts"])
        references = [n for t in texts.values() for n in NAME.findall(t)]
        if v.get("specialisation"):
            # a specialisation drops most consumers: only what it still references has to resolve
            report(f"{label}/names-installed-by-home",
                   missing_names(texts, home) or ([] if references else ["no reference found"]))
            report(f"{label}/font-files-exist",
                   [f"missing {p}" for t in texts.values() for p in FONT_FILE.findall(t) if not os.path.isfile(p)])
            report(f"{label}/no-fallback-left", sorted(k for k, t in texts.items() if RESIDUE.search(t)))
            continue

        report(f"{label}/names-installed-by-home",
               missing_names(texts, home) or ([] if len(references) >= 10 else [f"only {len(references)} references found"]))

        bad = []
        for what, pattern, kind in CONSUMERS:
            if what == "font.json mono" and not v["explicit"]:
                continue
            if what == "hyprlock" and v["catppuccin"]:
                # the catppuccin theme is set in the plain variant
                kind = "name"
            hits = [t for k, t in texts.items() if re.search(pattern, k)]
            if not hits:
                bad.append(f"{what}: no file")
            elif not any(re.search(re.escape(v[kind]) + r"(?! Mono| Propo)", t) for t in hits):
                bad.append(f"{what}: does not name '{v[kind]}'")
        report(f"{label}/consumers-name-the-font", bad)

        ttf = [p for t in texts.values() for p in FONT_FILE.findall(t)]
        panel_ttf = FONT_FILE.findall(texts.get("sensor-panel", ""))
        chosen_roots = tuple(p + "/" for p in v["chosenFonts"])
        bad = [f"missing {p}" for p in ttf if not os.path.isfile(p)]
        if not v.get("standalone") and (len(panel_ttf) != 1 or not panel_ttf[0].startswith(chosen_roots)):
            bad.append(f"sensor panel TTF is not from the chosen font: {panel_ttf}")
        report(f"{label}/font-files-exist", bad)

        drawn = glyphs(t for k, t in texts.items() if DRAWN.search(k) and k not in panel)
        installed = charset(font_dirs(v["systemFonts"] + v["homeFonts"]))
        chosen = charset(font_dirs(v["chosenFonts"]))
        report(f"{label}/glyphs-covered",
               uncovered(drawn, installed) or ([] if drawn else ["no glyph found"]))

        icons = {c for c in drawn if private_use(c)}
        report(f"{label}/icons-in-chosen-font",
               uncovered(icons, chosen) or ([] if len(icons) >= 5 else [f"only {len(icons)} icons"]))
        report(f"{label}/lazygit-glyphs", lazygit_bad(lazygit_source, texts, chosen, installed))

        if not v.get("standalone"):
            unread = [os.path.basename(s) for s in sources
                      if not any(read(s).split("\n", 1)[1] in body for body in texts.values())]
            report(f"{label}/drawing-scripts-scanned", unread)
            panel_glyphs = glyphs(panel.values())
            if len(panel_ttf) == 1 and os.path.isfile(panel_ttf[0]):
                report(f"{label}/panel-glyphs-in-ttf",
                       uncovered(panel_glyphs, charset(panel_ttf))
                       or ([] if any(map(private_use, panel_glyphs)) else ["no panel icon found"]))
            else:
                report(f"{label}/panel-glyphs-in-ttf", ["no TTF"])

        residue = sorted(k for k, t in texts.items() if RESIDUE.search(t))
        if v["explicit"]:
            report(f"{label}/no-fallback-left", residue)
        else:
            report("control/fallback-is-detected", [] if len(residue) >= 5 else [f"only {residue}"])

    report("control/escaped-glyph-detected",
           [] if glyphs([r'a = "\U0010fffd \uf015" &#x2713; chr(0x2717)']) == {0x10FFFD, 0xF015, 0x2713, 0x2717}
           else ["escaped code points not collected"])
    report("control/lazygit-old-icons-detected",
           [] if lazygit_bad(lazygit_source, {"lazygit/config.yml": "nerdFontsVersion: '2'"},
                             charset(font_dirs(variants["unset"]["chosenFonts"])), None)
           else ["removed Nerd Fonts 2 icons not reported"])
    report("control/missing-name-detected",
           [] if missing_names({"x": "font: Nope Nerd Font Propo"}, {"Nope Nerd Font"}) else ["planted name not reported"])
    anything = charset(font_dirs(variants["unset"]["systemFonts"]))
    report("control/missing-glyph-detected",
           [] if uncovered({0x41, 0x10FFFD}, anything) == ["U+10FFFD"] else ["unassigned code point reported as covered"])


main()
