#!/usr/bin/env python3
"""Waybar contrast checker: see test-waybar-contrast-readme.md."""
import ast
import json
import os
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[4] / "modules/nixos/services/sensor-panel"))
import metrics as METRICS

TEXT_MIN = 4.5
ICON_MIN = 3.0
CENTER_STATES = ("normal", "airplane", "low", "critical")
PERF_STATES = ("normal", "hot")
ICON_MODULES = ("custom/control-center", "custom/performance")
WHITE = (1.0, 1.0, 1.0)
BLACK = (0.0, 0.0, 0.0)

R, G, B, Y, X = "\033[0;31m", "\033[0;32m", "\033[1;33m", "\033[2m", "\033[0m"


class CssError(Exception):
    pass


def parse_color(v, defs=None):
    v = v.strip().lower()
    if v in ("transparent", "none"):
        return (0.0, 0.0, 0.0, 0.0)
    m = re.fullmatch(r"#([0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})", v)
    if m:
        h = m.group(1)
        if len(h) == 3:
            h = "".join(c * 2 for c in h)
        a = int(h[6:8], 16) / 255 if len(h) == 8 else 1.0
        return (int(h[0:2], 16) / 255, int(h[2:4], 16) / 255, int(h[4:6], 16) / 255, a)
    m = re.fullmatch(r"rgba?\(([^)]*)\)", v)
    if m:
        p = [x.strip() for x in m.group(1).split(",")]
        if len(p) in (3, 4):
            ch = [float(x[:-1]) / 100 if x.endswith("%") else float(x) / 255 for x in p[:3]]
            a = float(p[3]) if len(p) == 4 else 1.0
            return (ch[0], ch[1], ch[2], a)
    m = re.fullmatch(r"alpha\((.*),\s*([0-9.]+)\)", v)
    if m:
        c = parse_color(m.group(1))
        return (c[0], c[1], c[2], c[3] * float(m.group(2)))
    raise CssError("unsupported color expression: " + v)


def lin(c):
    return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4


def lum(rgb):
    return 0.2126 * lin(rgb[0]) + 0.7152 * lin(rgb[1]) + 0.0722 * lin(rgb[2])


def ratio(a, b):
    la, lb = lum(a), lum(b)
    hi, lo = max(la, lb), min(la, lb)
    return (hi + 0.05) / (lo + 0.05)


def over(top, under):
    a = top[3]
    return tuple(top[i] * a + under[i] * (1 - a) for i in range(3))


def hexof(rgba):
    return "#%02x%02x%02x" % tuple(round(max(0, min(1, c)) * 255) for c in rgba[:3])


class Css:
    def __init__(self, text):
        text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
        self.defs = dict(re.findall(r"@define-color\s+(\w+)\s+([^;]+);", text))
        text = re.sub(r"@define-color\s+[^;]+;", "", text)
        self.rules = []
        for sel, body in re.findall(r"([^{}]+)\{([^{}]*)\}", text):
            decls = {}
            for d in body.split(";"):
                if ":" in d:
                    k, val = d.split(":", 1)
                    decls[k.strip()] = re.sub(r"\s*!important", "", val).strip()
                    # the shorthand has to reset an earlier, less specific background-color
                    if k.strip() == "background":
                        decls["background-color"] = decls["background"]
            for s in sel.split(","):
                s = s.strip()
                if s:
                    self.rules.append((s, decls, len(self.rules)))
        self.cache = {}

    def resolve(self, val):
        def sub(m):
            if m.group(1) not in self.defs:
                raise CssError("unresolved @" + m.group(1))
            return self.defs[m.group(1)]
        return re.sub(r"@(\w+)", sub, val)

    def tokens(self, sel):
        out, cur, depth = [], "", 0
        i = 0
        comb = " "
        parts = []
        for ch in sel:
            if ch == "(":
                depth += 1
            if ch == ")":
                depth -= 1
            if depth == 0 and ch in " >":
                if cur:
                    parts.append((comb, cur))
                    cur, comb = "", " "
                if ch == ">":
                    comb = ">"
                continue
            cur += ch
        if cur:
            parts.append((comb, cur))
        return parts

    def match_compound(self, comp, node):
        m = re.match(r"(\*|[a-zA-Z][\w-]*)?", comp)
        tag = m.group(1)
        rest = comp[m.end():]
        spec = [0, 0, 0]
        if tag and tag != "*":
            if node["tag"] != tag:
                return None
            spec[2] += 1
        while rest:
            m = re.match(r"#([\w-]+)", rest)
            if m:
                if node.get("id") != m.group(1):
                    return None
                spec[0] += 1
                rest = rest[m.end():]
                continue
            m = re.match(r"\.([\w-]+)", rest)
            if m:
                if m.group(1) not in node.get("classes", ()):
                    return None
                spec[1] += 1
                rest = rest[m.end():]
                continue
            m = re.match(r":not\(([^)]*)\)", rest)
            if m:
                inner = self.match_compound(m.group(1), node)
                if inner is not None:
                    return None
                rest = rest[m.end():]
                spec[1] += 1
                continue
            m = re.match(r":([\w-]+)", rest)
            if m:
                if m.group(1) not in ("hover", "active", "focus", "focus-visible", "checked", "disabled"):
                    raise CssError("unsupported pseudo-class :" + m.group(1))
                if m.group(1) not in node.get("pseudo", ()):
                    return None
                spec[1] += 1
                rest = rest[m.end():]
                continue
            raise CssError("unsupported selector fragment: " + comp)
        return spec

    def match_chain(self, parts, idx, chain, pos):
        comb, comp = parts[idx]
        s = self.match_compound(comp, chain[pos])
        if s is None:
            return None
        if idx == 0:
            return s
        prev = idx - 1
        cands = [pos - 1] if comb == ">" else range(pos - 1, -1, -1)
        for p in cands:
            if p < 0:
                break
            r = self.match_chain(parts, prev, chain, p)
            if r is not None:
                return [s[i] + r[i] for i in range(3)]
        return None

    def style(self, chain, pos):
        key = (tuple(json.dumps(n, sort_keys=True, default=sorted) for n in chain[: pos + 1]),)
        if key in self.cache:
            return self.cache[key]
        hits = []
        for sel, decls, order in self.rules:
            r = self.match_chain(self.tokens(sel), len(self.tokens(sel)) - 1, chain, pos)
            if r is not None:
                hits.append((tuple(r), order, decls))
        hits.sort(key=lambda h: (h[0], h[1]))
        st = {}
        for _, _, decls in hits:
            for k, v in decls.items():
                st[k] = v
        self.cache[key] = st
        return st

    def fg(self, chain):
        for pos in range(len(chain) - 1, -1, -1):
            c = self.style(chain, pos).get("color")
            if c is not None:
                return parse_color(self.resolve(c))
        raise CssError("no color resolved")

    def bg_layers(self, chain):
        layers = []
        for pos in range(len(chain) - 1, -1, -1):
            st = self.style(chain, pos)
            if st.get("opacity") == "0":
                return None
            if "background-image" in st and st["background-image"] not in ("none",):
                raise CssError("background-image unsupported")
            val = st.get("background-color", st.get("background"))
            if val is None:
                continue
            c = parse_color(self.resolve(val))
            if c[3] <= 0:
                continue
            layers.append(c)
            if c[3] >= 1:
                break
        return list(reversed(layers))


def judge(fg, layers, minimum):
    if not layers:
        return "WARN", None, None
    worst = None
    for backdrop in (WHITE, BLACK):
        bg = backdrop
        for l in layers:
            bg = over(l, bg)
        f = over(fg, bg) if fg[3] < 1 else fg[:3]
        r = ratio(f, bg)
        if worst is None or r < worst[0]:
            worst = (r, bg)
    return ("PASS" if worst[0] >= minimum else "FAIL"), worst[1], worst[0]


def slot_names(palette):
    inv = {}
    for k, v in palette.items():
        inv.setdefault("#" + v.lower(), []).append(k)
    return inv


SPAN = re.compile(r"<span\s([^>]*)>")
ATTR = re.compile(r"(color|foreground|fgcolor|background|bgcolor)=[\"']?(#[0-9a-fA-F]{6,8})")


def spans_in(s):
    out = []
    for m in SPAN.finditer(s):
        a = {}
        for k, v in ATTR.findall(m.group(1)):
            a["bg" if k in ("background", "bgcolor") else "fg"] = v.lower()
        if "fg" in a or "bg" in a:
            out.append(a)
    return out


def strings(v):
    if isinstance(v, str):
        yield v
    elif isinstance(v, dict):
        for x in v.values():
            yield from strings(x)
    elif isinstance(v, list):
        for x in v:
            yield from strings(x)


def node(tag, id_=None, classes=(), pseudo=()):
    return {"tag": tag, "id": id_, "classes": sorted(classes), "pseudo": sorted(pseudo)}


def module_id(name):
    base = name.split("/", 1)[1] if name.split("/", 1)[0] in ("hyprland", "niri") else name
    return base.replace("/", "-")


def is_box(name):
    return name in ("hyprland/workspaces", "niri/workspaces", "hyprland/window", "niri/window")


def states_for(name, cfg):
    if name.endswith("/workspaces"):
        return [("default", (), ()), ("hover", (), ("hover",)), ("active", ("active",), ()),
                ("active+hover", ("active",), ("hover",)), ("urgent", ("urgent",), ()),
                ("focused", ("focused",), ())]
    if name == "custom/coffee":
        return [("off", ("off",), ()), ("active", ("active",), ())]
    if name == "custom/control-center":
        return [(s, (s,), ()) for s in CENTER_STATES]
    if name == "custom/performance":
        return [(s, (s,), ()) for s in PERF_STATES]
    return [("normal", (), ())]


def only_span(cfg, state):
    icons = cfg.get("format-icons")
    icon = icons.get(state, "") if isinstance(icons, dict) else ""
    return cfg.get("format") == "{icon}" and re.fullmatch(r"<span color='#[0-9a-fA-F]{6}'>[^<]*</span>", icon) is not None


def unjudged_center_text(rows):
    """control-center states whose battery percentage (CSS-coloured, outside the icon span) got no text row."""
    seen = {r[1] for r in rows if r[2] == "text"}
    return [s for s in CENTER_STATES if f"custom/control-center[{s}]" not in seen]


def ring_row(css, el, chain, minimum, slots, layers):
    shadow = css.style(chain, len(chain) - 1).get("box-shadow", "")
    m = re.match(r"inset 0 0 0 [1-9]\d*px (@\w+|#[0-9a-fA-F]{6})", shadow)
    if not m:
        return ("FAIL", el, "ring", None, None, None, "no inset ring: " + shadow)
    return judged(el, "ring", parse_color(css.resolve(m.group(1))), layers, minimum, slots)


def alarm_rows(css, name, label, chain, layers, slots):
    el = f"{name}[{label}]"
    if label == "low":
        return [ring_row(css, el + " ring", chain, ICON_MIN, slots, layers)]
    if label == "critical":
        got, want = hexof(layers[-1]), css.resolve("@base08").strip().lower()
        return [("PASS" if got == want else "FAIL", el + " red-fill", "fill", None, got, None, f"want base08 {want}")]
    return []


def pill_rows(css, el, chain, layers, slots):
    """A missing pill selector would only WARN as "no background", so require it."""
    want = css.defs.get("base01", "").strip().lower()
    got = hexof(layers[-1]) if layers else None
    hover = chain[:-1] + [{**chain[-1], "pseudo": ["hover"]}]
    rest = css.style(chain, len(chain) - 1).get("box-shadow", "")
    lit = css.style(hover, len(hover) - 1).get("box-shadow", "")
    return [("PASS" if got == want else "FAIL", el + " pill", "fill", None, got, None, f"want base01 {want}"),
            ("PASS" if "@base05" in lit and lit != rest else "FAIL", el + " hover hairline", "ring", None, None, None, lit)]


def module_rows(css, name, cfg, slots):
    rows = []
    mid = module_id(name)
    extra = [cfg["class"]] if isinstance(cfg.get("class"), str) else list(cfg.get("class", [])) if isinstance(cfg.get("class"), list) else []
    side = [node("window", "waybar"), node("box"), node("box", None, ["modules-right"]), node("widget")]
    for label, classes, pseudo in states_for(name, cfg):
        if name.endswith("/workspaces"):
            chain = side + [node("box", mid), node("button", None, classes, pseudo), node("label")]
        elif is_box(name):
            chain = side + [node("box", mid, list(classes) + extra, pseudo), node("label")]
        else:
            chain = side + [node("label", mid, list(classes) + extra, pseudo)]
        el = f"{name}[{label}]"
        layers = css.bg_layers(chain)
        if layers is None:
            rows.append(("SKIP", el, "invisible (opacity 0)", None, None, None, ""))
            continue
        fg = css.fg(chain)
        if name in ("custom/performance", "cffi/shelf"):
            rows += pill_rows(css, el, chain, layers, slots)
        if not (name in ICON_MODULES and only_span(cfg, label)):
            rows.append(judged(el, "text", fg, layers, TEXT_MIN, slots))
        if name == "custom/control-center":
            rows += alarm_rows(css, name, label, chain, layers, slots)
        keys = [k for k in cfg if k.startswith("format") and k != "format-icons"]
        if not name.endswith("/workspaces"):
            keys = keys + [k for k in cfg if k in ("exec", "rewrite")]
        if name in ICON_MODULES:
            keys = keys + ["format-icons"]
        seen = set()
        for k in keys:
            src = cfg[k].get(label, "") if k == "format-icons" and isinstance(cfg[k], dict) else cfg[k]
            for s in strings(src):
                for sp in spans_in(s):
                    if "fg" not in sp:
                        continue
                    sl = layers
                    if "bg" in sp:
                        sl = [parse_color(sp["bg"])]
                    sig = (sp.get("fg"), sp.get("bg"))
                    if sig in seen:
                        continue
                    seen.add(sig)
                    rows.append(judged(f"{el} span({k})", "span", parse_color(sp["fg"]), sl, ICON_MIN, slots))
        for k in cfg:
            if k.startswith("tooltip-format"):
                tl = css.bg_layers(tooltip_chain())
                for s in strings(cfg[k]):
                    for sp in spans_in(s):
                        if "fg" in sp:
                            rows.append(judged(f"{el} tooltip-span({k})", "span", parse_color(sp["fg"]), tl, ICON_MIN, slots))
        if name == "custom/performance" and "performance.py" in str(cfg.get("exec", "")):
            rows += value_rows(css, el, cfg["exec"], slots)
        if name == "custom/tags" and "awk" in str(cfg.get("exec", "")):
            rows += tag_rows(css, el, cfg["exec"], layers, slots)
    return rows


def value_rows(css, el, command, slots):
    """The status-coloured numbers of the performance tooltip, shaded by the script's own metrics.py."""
    found = dict(re.findall(r"--color-(ok|warn|hot|busy)=(#[0-9a-fA-F]{6})", command))
    background = re.search(r"--color-bg=(#[0-9a-fA-F]{6})", command)
    if len(found) < 4 or not background:
        return [("FAIL", f"{el} tooltip-value") + ("colours not passed",) * 6]
    shades = METRICS.status_colours(*(METRICS.rgb(found[n]) for n in ("ok", "warn", "hot", "busy")),
                                    METRICS.rgb(background.group(1)))
    layers = css.bg_layers(tooltip_chain())
    return [judged(f"{el} tooltip-value({state})", "text", parse_color("#%02x%02x%02x" % shade), layers, TEXT_MIN, slots)
            for state, shade in shades.items()]


def tooltip_chain():
    return [node("tooltip", None, ["background"]), node("box"), node("label")]


def tag_rows(css, el, script, layers, slots):
    v = {k: val.lower() for k, val in re.findall(r"-v\s+(\w+)='(#[0-9a-fA-F]{6})'", script)}
    need = ("active_bg", "active_fg", "active_ring", "occupied", "empty")
    if any(k not in v for k in need):
        return [("FAIL", f"{el} tags-awk", "text", None, None, None, "cannot parse awk -v colors: " + ",".join(sorted(v)))]
    return [
        judged(f"{el} tag-active", "text", parse_color(v["active_fg"]), [parse_color(v["active_bg"])], TEXT_MIN, slots),
        judged(f"{el} tag-active-underline", "span", parse_color(v["active_ring"]), [parse_color(v["active_bg"])], ICON_MIN, slots),
        judged(f"{el} tag-occupied", "text", parse_color(v["occupied"]), layers, TEXT_MIN, slots),
        judged(f"{el} tag-empty", "text", parse_color(v["empty"]), layers, TEXT_MIN, slots),
    ]


def judged(el, kind, fg, layers, minimum, slots):
    st, bg, r = judge(fg, layers, minimum)
    names = slots.get(hexof(fg), [])
    note = "/".join(names)
    if st == "WARN":
        return (st, el, kind, hexof(fg), "transparent", None, note)
    bgn = "/".join(slots.get(hexof(bg), []))
    return (st, el, kind, hexof(fg), hexof(bg), r, f"{note} on {bgn}".strip())


def analyse(css_text, cfg_text, palette):
    css = Css(css_text)
    bars = json.loads(cfg_text)
    bars = bars if isinstance(bars, list) else [bars]
    bar = bars[0]
    slots = slot_names(palette)
    rows = []
    mods = bar.get("modules-left", []) + bar.get("modules-center", []) + bar.get("modules-right", [])
    for name in mods:
        rows += module_rows(css, name, bar.get(name, {}), slots)
    tl = css.bg_layers(tooltip_chain())
    rows.append(judged("tooltip", "text", css.fg(tooltip_chain()), tl, TEXT_MIN, slots))
    return css, rows, len(mods)


def panel_chain(*tail):
    return [node("window", None, ["catcher"]), node("box"), node("box", None, ["panel"])] + list(tail)


SURFACE_SLOTS = {"panel": "base00", "tile": "base01", "line": "base05", "alarm": "base08"}
PAINT_PATTERNS = {
    "panel": r'paint\(self, snapshot, rgba\("(\w+)"\)',
    "tile": r'fill = rgba\("(\w+)" if tile\.has_css_class\("confirm"\) else "(\w+)"\)',
    "ring": r'FOCUS_VISIBLE:\s+paint\(tile, snapshot, fill, rgba\("(\w+)"\)',
    "confirm drops the icon accent": r"glyph\.set_text\(glyph\.get_text\(\)\)",
}
COLOR_PROPS = ("color", "background", "border", "outline", "box-shadow", "text-shadow", "caret-color")
CSS_KEYWORDS = {"none", "transparent", "inherit", "solid", "inset", "alpha", "px", "background", "color"}


def paint_names(source):
    """Which entry of the colors json control-center.py paints behind each surface."""
    found = {k: re.search(p, source) for k, p in PAINT_PATTERNS.items()}
    missing = sorted(k for k, m in found.items() if m is None)
    if missing:
        raise CssError(f"cannot find the paint calls in control-center.py: {missing}")
    return {"panel": found["panel"][1], "confirm": found["tile"][1], "tile": found["tile"][2], "ring": found["ring"][1]}


def hardcoded_css(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    bad = re.findall(r"@define-color[^;]*;", text)
    for body in re.findall(r"\{([^{}]*)\}", text):
        for decl in body.split(";"):
            prop, _, value = decl.partition(":")
            if not prop.strip().startswith(COLOR_PROPS):
                continue
            rest = re.sub(r"@\w+|(?<![#\w])\d*\.?\d+(px|%)?", " ", value)
            if "#" in rest or set(re.findall(r"[a-zA-Z-]+", rest)) - CSS_KEYWORDS:
                bad.append(decl.strip())
    return bad


def hardcoded_py(source):
    named = {"white", "black", "red", "green", "blue", "yellow", "orange", "purple", "gray", "grey", "cyan", "magenta"}
    bad = []
    for n in ast.walk(ast.parse(source)):
        if isinstance(n, ast.Constant) and isinstance(n.value, str):
            if n.value.lower() in named or re.search(r"#(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{3})\b|\b(?:rgb|hsl)a?\(", n.value):
                bad.append(n.value[:60])
        elif isinstance(n, ast.Call) and getattr(n.func, "attr", "") == "RGBA" and (n.args or n.keywords):
            bad.append("Gdk.RGBA(...) with literal channels")
        elif isinstance(n, ast.Assign) and any(getattr(t, "attr", "") in ("red", "green", "blue") for t in n.targets):
            bad.append("RGBA channel assignment")
    return bad


def panel_rows(css_text, cfg_text, palette, names):
    css = Css(css_text)
    colors = json.loads(cfg_text)["colors"]
    slots = slot_names(palette)
    rows = []

    def verdict(ok, el, got, note):
        rows.append(("PASS" if ok else "FAIL", el, "fill", None, got, None, note))

    absent = sorted({*SURFACE_SLOTS, "ring", *names.values()} - set(colors))
    if absent:
        verdict(False, "panel surface colors", None, f"missing in control-center.json: {absent}")
        return css, rows
    for key, slot in SURFACE_SLOTS.items():
        want = "#" + palette[slot].lower() if palette else colors[key].lower()
        verdict(colors[key].lower() == want, f"panel json colors.{key}", colors[key], f"want {slot}")
    want = css.defs.get("ring_visible", "").lower()
    verdict(colors["ring"].lower() == want, "panel json colors.ring", colors["ring"], "want @ring_visible")

    def behind(chain, surface, name):
        """The painted fill, then whatever CSS draws on top of it below the painted widget."""
        layers = [parse_color(colors[name])]
        for pos in range(surface + 1, len(chain)):
            st = css.style(chain, pos)
            val = st.get("background-color", st.get("background"))
            if val is not None and parse_color(css.resolve(val))[3] > 0:
                layers.append(parse_color(css.resolve(val)))
        return layers

    heading = panel_chain(node("label", None, ["heading"]))
    rows.append(judged("panel heading", "text", css.fg(heading), behind(heading, 2, names["panel"]), TEXT_MIN, slots))

    def tile(tag="button", id_="mic", classes=(), pseudo=()):
        return panel_chain(node("box"), node(tag, id_, ["tile", *classes], pseudo))

    for state, args, fill in (("tile", {}, "tile"), ("hover", {"pseudo": ("hover",)}, "tile"),
                              ("battery", {"tag": "box", "id_": "battery"}, "tile"),
                              ("confirm", {"classes": ("confirm",)}, "confirm"),
                              ("confirm+hover", {"classes": ("confirm",), "pseudo": ("hover",)}, "confirm")):
        chain = tile(**args)
        for part in ("title", "value", "icon"):
            leaf = chain + [node("box"), node("label", None, [part])]
            layers = behind(leaf, len(chain) - 1, names[fill])
            rows.append(judged(f"panel {state} {part}", "text", css.fg(leaf), layers, TEXT_MIN, slots))
    layers = [parse_color(colors[names["tile"]])]
    for name, color in sorted(colors.items()):
        if name.startswith("base"):
            rows.append(judged(f"panel tile icon colors.{name}", "span", parse_color(color), layers, ICON_MIN, slots))
    rows.append(judged("panel focus ring", "ring", parse_color(colors[names["ring"]]), layers, ICON_MIN, slots))
    tip = css.bg_layers(tooltip_chain())
    if tip and tip[0][3] >= 1:
        rows.append(judged("panel tooltip", "text", css.fg(tooltip_chain()), tip, TEXT_MIN, slots))
    else:
        verdict(False, "panel tooltip", None, "no opaque tooltip background")
    return css, rows


SHELF_ELEMENTS = (
    ("title", TEXT_MIN, [node("label", None, ["title"])]),
    ("dim text", TEXT_MIN, [node("label", None, ["dim"])]),
    ("header button", TEXT_MIN, [node("button", None, ["action"]), node("label")]),
    ("recently removed button", TEXT_MIN, [node("button", None, ["more"]), node("label")]),
    ("drag handle", TEXT_MIN, [node("label", None, ["handle"])]),
    ("row name", TEXT_MIN, [node("box", None, ["row"]), node("label")]),
    ("row type count", TEXT_MIN, [node("box", None, ["row"]), node("label", None, ["dim"])]),
    ("row icon", ICON_MIN, [node("box", None, ["row"]), node("button", None, ["icon"]), node("label")]),
    ("selected row name", TEXT_MIN, [node("box", None, ["row", "selected"]), node("label")]),
    ("selected row icon", ICON_MIN, [node("box", None, ["row", "selected"]), node("button", None, ["icon"]), node("label")]),
)
PIN_STATES = tuple(
    (prefix + state, [node("box", None, ["row", *row]), node("button", None, ["icon", "pin", *classes], pseudo), node("label")])
    for prefix, row in (("", ()), ("selected ", ("selected",)))
    for state, classes, pseudo in (("pinned icon", ("pinned",), ()),
                                   ("pinned icon hover", ("pinned",), ("hover",)),
                                   ("unpinned pin icon hover", (), ("hover",)))
)
SHELF_ELEMENTS += tuple((el, ICON_MIN, tail) for el, tail in PIN_STATES)


def shelf_paint(source):
    found = re.search(r'append_fill\(path\(0\), Gsk\.FillRule\.WINDING, rgba\("(\w+)"\)\)', source)
    if not found:
        raise CssError("cannot find the panel paint call in shelf.py")
    return found[1]


def shelf_chain(tail):
    return [node("window", None, ["shelf"]), node("box", None, ["panel"])] + tail


def shelf_layers(css, paint, chain):
    layers = [parse_color(paint)]
    for pos in range(2, len(chain)):
        st = css.style(chain, pos)
        val = st.get("background-color", st.get("background"))
        if val is not None and parse_color(css.resolve(val))[3] > 0:
            layers.append(parse_color(css.resolve(val)))
    return layers


def flatten(layers):
    out = layers[0][:3]
    for layer in layers[1:]:
        out = over(layer, out)
    return out


def shelf_rows(css_text, cfg_text, palette, name):
    css = Css(css_text)
    paint = json.loads(cfg_text)["colors"][name]
    slots = slot_names(palette)
    return [judged(f"shelf {el}", "text", css.fg(shelf_chain(tail)), shelf_layers(css, paint, shelf_chain(tail)), minimum, slots)
            for el, minimum, tail in SHELF_ELEMENTS]


def shelf_pin_rows(css_text, cfg_text, palette, name):
    """The pin button paints @ring_warn; it must stand off an unselected row. On a selected row the ratio is only noted."""
    css = Css(css_text)
    paint = json.loads(cfg_text)["colors"][name]
    slots = slot_names(palette)
    want = css.defs.get("ring_warn", "").strip().lower()
    rows = []
    for el, tail in PIN_STATES:
        chain = shelf_chain(tail)
        row = flatten(shelf_layers(css, paint, chain[:3]))
        fill = flatten(shelf_layers(css, paint, chain[:4]))
        r = ratio(fill, row)
        ok = hexof(fill) == want and (el.startswith("selected") or r >= ICON_MIN)
        note = f"fill vs row {r:.2f}, want @ring_warn {want}" + (" (noted only)" if el.startswith("selected") else "")
        rows.append(("PASS" if ok else "FAIL", f"shelf {el} fill", "fill", hexof(fill), hexof(row), r,
                     f"{'/'.join(slots.get(hexof(row), []))} {note}".strip()))
    return rows


def synth_shelf(fg="#000000", selected="#000000", name="panel", extra=""):
    css = (f"* {{ color: {fg}; }}\n.row.selected label {{ color: {selected}; }}\n" + extra)
    rows = shelf_rows(css, json.dumps({"colors": {"panel": "#ffffff", "line": "#000000"}}), {}, name)
    return sorted(r[1] for r in rows if r[0] == "FAIL")


def synth_pin(fill="#000000", glyph="#ffffff", selector=".row button.pinned, .row button.pin:hover", extra=""):
    css = (f"@define-color ring_warn #000000;\n* {{ color: #000000; }}\n.row {{ background: #ffffff; }}\n"
           ".row.selected, .row.selected label { background-color: #eeeeee; }\n"
           f"{selector} {{ background: {fill}; }}\n"
           f".row button.pinned label, .row button.pin:hover label {{ background: none; color: {glyph}; }}\n" + extra)
    args = (css, json.dumps({"colors": {"panel": "#ffffff"}}), {}, "panel")
    return sorted(r[1] for r in shelf_pin_rows(*args) + shelf_rows(*args) if r[0] == "FAIL" and "pin" in r[1])


def line(status, scheme, wm, el, kind, fg, bg, r, note):
    col = {"PASS": G, "FAIL": R, "WARN": Y, "SKIP": Y}[status]
    rs = "-" if r is None else f"{r:5.2f}"
    return f"  {col}{status:4}{X} {scheme:17} {wm:9} {el:58} {kind:5} fg={fg or '-':8} bg={bg or '-':11} {rs}  {note}"


def notification_icons(cfg_text, rows):
    """The unread and do-not-disturb spans passed to jq that no row judged."""
    bars = json.loads(cfg_text)
    bar = bars[0] if isinstance(bars, list) else bars
    script = bar.get("custom/notification", {}).get("exec", "")
    colors = dict(re.findall(r"""--arg (on|dnd) "<span color='(#[0-9a-fA-F]{6})'>""", script))
    judged_fg = {r[3] for r in rows if r[1].startswith("custom/notification") and r[2] == "span"}
    return [k for k in ("on", "dnd") if k not in colors or hexof(parse_color(colors[k])) not in judged_fg]


def synth_notification(dnd):
    css = "window#waybar { color: #000000; }\n#custom-notification { background-color: #ffffff; }\ntooltip { background-color: #ffffff; color: #000000; }"
    script = f"""x --arg on "<span color='#000000'>a</span>" --arg dnd "<span color='{dnd}'>b</span>" """
    cfg = json.dumps({"modules-right": ["custom/notification"], "custom/notification": {"format": "{}", "exec": script}})
    _, rows, _ = analyse(css, cfg, {})
    return cfg, rows


def synth(text_fg, span_fg, bg="#ffffff"):
    css = f"@define-color pill {bg};\nwindow#waybar {{ background-color: transparent; color: #000000; }}\n#clock {{ background-color: @pill; color: {text_fg}; }}\ntooltip {{ background-color: #ffffff; color: #000000; }}"
    cfg = json.dumps({"modules-right": ["clock"], "clock": {"format": f"<span color='{span_fg}'>x</span> t"}})
    _, rows, _ = analyse(css, cfg, {})
    pick = lambda kind: [r[0] for r in rows if r[1].startswith("clock") and r[2] == kind]
    return pick("text"), pick("span")


def synth_center(span_fg="#000000", ring="#000000", fill="#cc0000", state="airplane", bg="#ffffff", bare_critical=False,
                 fmt="{icon}{text}", text="#000000", crit_text="#ffffff"):
    css = (f"@define-color pill {bg}; @define-color base08 #cc0000;\nwindow#waybar {{ background-color: transparent; color: #000000; }}\n"
           f"#custom-control-center {{ background-color: @pill; color: {text}; }}\n"
           f"#custom-control-center.low {{ box-shadow: inset 0 0 0 3px {ring}, 0 1px 3px rgba(0, 0, 0, 0.35); }}\n"
           f"#custom-control-center.critical {{ background-color: {fill}; color: {crit_text}; }}\n"
           "tooltip { background-color: #ffffff; color: #000000; }")
    icons = {s: "<span color='#000000'>a</span>" for s in CENTER_STATES}
    icons["critical"] = "<span color='#ffffff'>a</span>"
    icons[state] = f"<span color='{span_fg}'>c</span>"
    if bare_critical:
        icons["critical"] = "a"
    cfg = json.dumps({"modules-right": ["custom/control-center"], "custom/control-center": {"format": fmt, "format-icons": icons}})
    _, rows, _ = analyse(css, cfg, {})
    pick = lambda suffix: [r[0] for r in rows if r[1] == "custom/control-center" + suffix]
    return {"text": pick("[critical]"), "pct": [v for s in CENTER_STATES for v in pick(f"[{s}]")],
            "unjudged": unjudged_center_text(rows), "span": pick(f"[{state}] span(format-icons)"), "ring": pick("[low] ring"), "fill": pick("[critical] red-fill")}


def synth_performance(hot="#000000", selectors="#custom-performance", hover="#custom-performance:hover"):
    css = ("@define-color base01 #ffffff; @define-color base05 #000000;\nwindow#waybar { background-color: transparent; color: #000000; }\n"
           f"{selectors} {{ background-color: @base01; color: #000000; }}\n"
           f"{hover} {{ box-shadow: inset 0 0 0 1px alpha(@base05, 0.5); }}\n"
           "tooltip { background-color: #ffffff; color: #000000; }")
    icons = {s: "<span color='#000000'>a</span>" for s in PERF_STATES}
    icons["hot"] = f"<span color='{hot}'>a</span>"
    cfg = json.dumps({"modules-right": ["custom/performance"], "custom/performance": {"format": "{icon}", "format-icons": icons}})
    _, rows, _ = analyse(css, cfg, {})
    return sorted(r[1] for r in rows if r[0] == "FAIL")


def synth_panel(confirm_fg="#ffffff", heading="#000000", extra="", names=None,
                tooltip="tooltip { background: #ffffff; }", **override):
    css = ("@define-color ring_visible #000000;\n* { color: #000000; }\n"
           f".heading {{ color: {heading}; }}\n"
           f"button.tile.confirm label {{ color: {confirm_fg}; }}\n" + tooltip + extra)
    colors = {"panel": "#ffffff", "tile": "#ffffff", "line": "#000000", "alarm": "#aa0000", "ring": "#000000",
              "base0A": "#000000", **override}
    names = {"panel": "panel", "tile": "tile", "confirm": "alarm", "ring": "ring", **(names or {})}
    _, rows = panel_rows(css, json.dumps({"colors": colors}), {}, names)
    return sorted({r[1] for r in rows if r[0] == "FAIL"})


def controls():
    res = []

    def chk(name, cond, detail=""):
        res.append((name, cond, detail))

    chk("ratio black/white is 21", abs(ratio((0, 0, 0), (1, 1, 1)) - 21) < 0.01)
    chk("ratio of equal colors is 1", abs(ratio((0.5, 0.5, 0.5), (0.5, 0.5, 0.5)) - 1) < 1e-9)
    s, _, r = judge((1, 1, 1, 1), [(0, 0, 0, 0.5)], TEXT_MIN)
    chk("alpha bg over white backdrop is the worst case and fails 4.5", s == "FAIL" and 3.5 < r < 4.2, f"{s} {r}")
    s, _, r = judge((1, 1, 1, 1), [(0, 0, 0, 1.0)], TEXT_MIN)
    chk("opaque black bg with white fg passes", s == "PASS" and r > 20)
    s, _, _ = judge((1, 1, 1, 1), [], TEXT_MIN)
    chk("no opaque background layer gives WARN", s == "WARN")
    mini = Css("@define-color a #111111; @define-color b #eeeeee;\n#x { color: @a; } .y { color: @b; } * { color: #888888; }\n.z:hover { color: #010101; } .w:not(.v) { color: #020202; }")
    n = [node("label", "x", ["y"])]
    chk("cascade: id beats class beats universal", mini.fg(n) == parse_color("#111111"))
    chk("cascade: class beats universal", mini.fg([node("label", None, ["y"])]) == parse_color("#eeeeee"))
    chk("pseudo-class only matches when set", mini.fg([node("label", None, ["z"])]) == parse_color("#888888") and mini.fg([node("label", None, ["z"], ["hover"])]) == parse_color("#010101"))
    chk(":not() excludes", mini.fg([node("label", None, ["w", "v"])]) == parse_color("#888888") and mini.fg([node("label", None, ["w"])]) == parse_color("#020202"))
    chk("same-specificity later rule wins", Css("* { color: #111111; } * { color: #222222; }").fg([node("label")]) == parse_color("#222222"))
    cases = [
        ("text fg == bg fails", synth("#ffffff", "#000000")[0], ["FAIL"]),
        ("span fg == bg fails", synth("#000000", "#ffffff")[1], ["FAIL"]),
        ("text at 4.4:1 fails", synth("#787878", "#000000")[0], ["FAIL"]),
        ("text at 4.6:1 passes", synth("#757575", "#000000")[0], ["PASS"]),
        ("span at 2.9:1 fails", synth("#000000", "#979797")[1], ["FAIL"]),
        ("span at 3.1:1 passes", synth("#000000", "#929292")[1], ["PASS"]),
        ("span at 4.4:1 passes (icon threshold is 3:1)", synth("#000000", "#787878")[1], ["PASS"]),
    ]
    cases += [
        ("control-center format-icons span at 1:1 fails", synth_center("#ffffff")["span"], ["FAIL"]),
        ("control-center format-icons span at 21:1 passes", synth_center("#000000")["span"], ["PASS"]),
        ("low ring at 1:1 fails", synth_center(ring="#ffffff")["ring"], ["FAIL"]),
        ("low ring at 21:1 passes", synth_center()["ring"], ["PASS"]),
        ("critical without the base08 fill fails", synth_center(fill="#00aa00")["fill"], ["FAIL"]),
        ("critical with the base08 fill passes", synth_center()["fill"], ["PASS"]),
        ("percentage beside a spanned icon is judged as text in every state", synth_center()["pct"], ["PASS"] * 4),
        ("percentage equal to its pill fails", synth_center(text="#ffffff")["pct"], ["FAIL", "FAIL", "FAIL", "PASS"]),
        ("percentage at 4.4:1 fails (text threshold, not 3:1)", synth_center(text="#787878")["pct"], ["FAIL", "FAIL", "FAIL", "PASS"]),
        ("critical percentage left in the pill text colour fails on the fill", synth_center(crit_text="#000000")["text"], ["FAIL"]),
        ("every percentage judged leaves nothing unjudged", synth_center()["unjudged"], []),
        ("fully spanned icon alone has no CSS text to judge", synth_center(fmt="{icon}")["text"], []),
        ("a format that drops the percentage is reported unjudged", synth_center(fmt="{icon}")["unjudged"], list(CENTER_STATES)),
        ("unspanned critical glyph is judged as text and fails", synth_center(fmt="{icon}", bare_critical=True, crit_text="#000000")["text"], ["FAIL"]),
        ("good synthetic panel has no FAIL", synth_panel(), []),
        ("panel accent equal to the tile fails", synth_panel(base0A="#ffffff"), ["panel tile icon colors.base0A"]),
        ("panel heading equal to the painted panel fails", synth_panel(heading="#ffffff"), ["panel heading"]),
        ("panel heading is judged on the colour the code paints", synth_panel(names={"panel": "line"}), ["panel heading"]),
        ("panel body text is judged on the colour the code paints", synth_panel(names={"tile": "line"}),
         sorted([f"panel {s} {p}" for s in ("tile", "hover", "battery") for p in ("title", "value", "icon")]
                + ["panel focus ring", "panel tile icon colors.base0A"])),
        ("panel CSS background over the paint is taken into account", synth_panel(extra=".value { background: #000000; }"),
         sorted(f"panel {s} value" for s in ("tile", "hover", "battery"))),
        ("panel confirm text equal to its fill fails", synth_panel(confirm_fg="#aa0000"),
         sorted(f"panel {s} {p}" for s in ("confirm", "confirm+hover") for p in ("title", "value", "icon"))),
        ("panel tooltip text equal to its background fails",
         synth_panel(extra=" tooltip label { color: #ffffff; }"), ["panel tooltip"]),
        ("panel tooltip without a background fails", synth_panel(tooltip=""), ["panel tooltip"]),
        ("panel focus ring equal to the tile fails", synth_panel(ring="#ffffff"),
         ["panel focus ring", "panel json colors.ring"]),
    ]
    cases += [
        ("good performance pill has no FAIL", synth_performance(), []),
        ("performance hot icon at 1:1 fails", synth_performance(hot="#ffffff"), ["custom/performance[hot] span(format-icons)"]),
        ("performance without its pill selector fails", synth_performance(selectors="#other"),
         sorted(f"custom/performance[{s}] pill" for s in PERF_STATES)),
        ("performance without its hover selector fails", synth_performance(hover="#other:hover"),
         sorted(f"custom/performance[{s}] hover hairline" for s in PERF_STATES)),
    ]
    cases += [
        ("do-not-disturb icon equal to its pill fails",
         [r[0] for r in synth_notification("#ffffff")[1] if r[2] == "span"], ["PASS", "FAIL"]),
        ("unread and do-not-disturb spans are both found", notification_icons(*synth_notification("#111111")), []),
        ("an unjudged do-not-disturb span is reported",
         notification_icons(synth_notification("#111111")[0], synth_notification("#000000")[1]), ["dnd"]),
    ]
    cases += [
        ("hardcoded hex in css is caught", bool(hardcoded_css(".a { color: #fff; }")), True),
        ("hardcoded named colour in css is caught", bool(hardcoded_css(".a { border: 1px solid red; }")), True),
        ("hardcoded rgba() in css is caught", bool(hardcoded_css(".a { box-shadow: 0 0 2px rgba(0, 0, 0, 0.3); }")), True),
        ("css define in the source file is caught", bool(hardcoded_css("@define-color a #000000;")), True),
        ("palette references in css are accepted", hardcoded_css("#add { background: alpha(@base00, 0.01); border: none; }"), []),
        ("hardcoded hex in python is caught", bool(hardcoded_py("x = f\"<span color='#ff0000'>{y}</span>\"")), True),
        ("hardcoded named colour in python is caught", bool(hardcoded_py("rgba('red')")), True),
        ("palette lookups in python are accepted", hardcoded_py("c = Gdk.RGBA()\nc.parse(colors['panel'])"), []),
    ]
    all_shelf = sorted(f"shelf {e[0]}" for e in SHELF_ELEMENTS)
    cases += [
        ("good synthetic shelf popup has no FAIL", synth_shelf(), []),
        ("shelf text equal to the painted panel fails", synth_shelf("#ffffff", "#ffffff"), all_shelf),
        ("shelf text is judged on the colour the code paints", synth_shelf(name="line"), all_shelf),
        ("selected shelf rows are judged with their own colour", synth_shelf(selected="#ffffff"),
         sorted(s for s in all_shelf if s.startswith("shelf selected"))),
        ("shelf CSS row background over the paint is taken into account", synth_shelf(extra=".row { background: #000000; }"),
         sorted(s for s in all_shelf if "row" in s or "pinned" in s)),
    ]
    every_pin = sorted(f"shelf {el}" for el, _ in PIN_STATES)
    every_fill = sorted(f"{el} fill" for el in every_pin)
    cases += [
        ("good synthetic pin has no FAIL, glyph label drops the selected row background", synth_pin(), []),
        ("a pin without its fill rule fails", synth_pin(selector=".other"), sorted(every_fill + every_pin)),
        ("a pin filled only when pinned fails on the hovered unpinned pin",
         synth_pin(selector=".row button.pinned", glyph="#ffffff"),
         sorted(f"shelf {p}unpinned pin icon hover{f}" for p in ("", "selected ") for f in ("", " fill"))),
        ("a pin glyph in the fill colour fails", synth_pin(glyph="#000000"), every_pin),
        ("a fill that does not stand off the row fails on unselected rows only",
         synth_pin(extra=".row:not(.selected) { background: #000000; }"),
         sorted(s for s in every_fill if not s.startswith("shelf selected"))),
    ]
    for name, got, want in cases:
        chk(f"synthetic css/config through analyse(): {name}", got == want, f"got {got}")
    return res


def main(path):
    data = json.load(open(path))
    fails = 0
    matrix = {}
    order = [k for k in data if data[k]["role"] == "control"] + [k for k in data if data[k]["role"] in ("scenario", "edge")]
    print("\nChecker controls")
    for name, ok, detail in controls():
        print(f"  {G + 'PASS' if ok else R + 'FAIL'}{X} {name} {detail if not ok else ''}")
        fails += 0 if ok else 1
    wms = ["hyprland", "niri", "mango", "driftwm"]
    module = Path(__file__).resolve().parents[4] / "modules/nixos/programs/waybar"
    source = Path(os.environ.get("CC_SRC", module / "control-center.py")).read_text()
    style = Path(os.environ.get("CC_CSS", module / "control-center.css")).read_text()
    print("\nControl center sources")
    for name, found in (("control-center.css", hardcoded_css(style)), ("control-center.py", hardcoded_py(source))):
        print(f"  {R + 'FAIL' if found else G + 'PASS'}{X} no hardcoded colour in {name} {found or ''}")
        fails += 1 if found else 0
    shelf_source = (module / "shelf/shelf.py").read_text()
    shelf_style = (module / "shelf/shelf.css").read_text()
    for name, found in (("shelf.css", hardcoded_css(shelf_style)), ("shelf.py", hardcoded_py(shelf_source))):
        print(f"  {R + 'FAIL' if found else G + 'PASS'}{X} no hardcoded colour in {name} {found or ''}")
        fails += 1 if found else 0
    try:
        names = paint_names(source)
        shelf_name = shelf_paint(shelf_source)
    except CssError as e:
        print(f"  {R}FAIL{X} {e}")
        return 1
    for sk in order:
        s = data[sk]
        flat = s["role"] == "edge"
        print(f"\n=== {sk} ({s['role']}, polarity {s['polarity']}, base00 #{s['palette']['base00']}, base05 #{s['palette']['base05']}) ===")
        if not s["polarityApplied"]:
            print(f"  {R}FAIL{X} stylix.polarity override did not apply")
            fails += 1
        for wm in wms:
            b = s["bars"][wm]
            counts = {"PASS": 0, "FAIL": 0, "WARN": 0, "SKIP": 0}
            if not b["css"] or not b["config"]:
                print(f"  {R}FAIL{X} {wm}: waybar css/config not generated")
                counts["FAIL"] += 1
                matrix[(sk, wm)] = counts
                fails += 1
                continue
            try:
                css, rows, nmods = analyse(b["css"], b["config"], s["palette"])
            except CssError as e:
                print(f"  {R}FAIL{X} {wm}: {e}")
                counts["FAIL"] += 1
                matrix[(sk, wm)] = counts
                fails += 1
                continue
            bad = [k for k in s["palette"] if css.defs.get(k, "").lower() != "#" + s["palette"][k].lower()]
            if bad:
                print(f"  {R}FAIL{X} {wm}: palette not applied to @define-color: {bad}")
                counts["FAIL"] += 1
                fails += 1
            if len(rows) < 12 or nmods < 5:
                print(f"  {R}FAIL{X} {wm}: only {len(rows)} elements from {nmods} modules, extraction is vacuous")
                counts["FAIL"] += 1
                fails += 1
            for row in rows:
                st = row[0]
                counts[st] += 1
                print(line(st, sk, wm, row[1], row[2], row[3], row[4], row[5], row[6]))
            rows_seen = rows
            if not b["panelCss"] or not b["panelConfig"]:
                print(f"  {R}FAIL{X} {wm}: control center css/json not generated")
                counts["FAIL"] += 1
            else:
                try:
                    pcss, prows = panel_rows(b["panelCss"], b["panelConfig"], s["palette"], names)
                except CssError as e:
                    print(f"  {R}FAIL{X} {wm} panel: {e}")
                    counts["FAIL"] += 1
                    prows = []
                else:
                    if any(pcss.defs.get(k, "").lower() != "#" + s["palette"][k].lower() for k in s["palette"]):
                        print(f"  {R}FAIL{X} {wm}: palette not applied to the panel @define-color")
                        counts["FAIL"] += 1
                for row in prows:
                    counts[row[0]] += 1
                    print(line(row[0], sk, wm, *row[1:]))
                rows_seen = rows + prows
            if not b["shelfCss"] or not b["shelfConfig"]:
                print(f"  {R}FAIL{X} {wm}: shelf css/json not generated")
                counts["FAIL"] += 1
            else:
                try:
                    shelf_args = (b["shelfCss"], b["shelfConfig"], s["palette"], shelf_name)
                    srows = shelf_rows(*shelf_args) + shelf_pin_rows(*shelf_args)
                except CssError as e:
                    print(f"  {R}FAIL{X} {wm} shelf: {e}")
                    counts["FAIL"] += 1
                    srows = []
                for row in srows:
                    counts[row[0]] += 1
                    print(line(row[0], sk, wm, *row[1:]))
                rows_seen = rows_seen + srows
            missing = [m for m in ("custom/control-center[low]", "custom/control-center[critical]", "custom/performance[hot] span", "custom/performance[hot] pill", "custom/coffee[off]", "cffi/shelf[normal] pill", "shelf selected pinned icon", "shelf selected unpinned pin icon hover fill", "panel confirm title", "panel tooltip")
                       if not any(r[1].startswith(m) for r in rows_seen)]
            if missing:
                print(f"  {R}FAIL{X} {wm}: elements never judged: {missing}")
                counts["FAIL"] += 1
            no_pct = unjudged_center_text(rows)
            if no_pct:
                print(f"  {R}FAIL{X} {wm}: control center percentage never judged: {no_pct}")
                counts["FAIL"] += 1
            unjudged = notification_icons(b["config"], rows)
            if unjudged:
                print(f"  {R}FAIL{X} {wm}: notification icons never judged: {unjudged}")
                counts["FAIL"] += 1
            matrix[(sk, wm)] = counts
            fails += counts["FAIL"] - (1 if bad else 0) - (1 if len(rows) < 12 or nmods < 5 else 0)
            if flat:
                texts = [r for r in rows if r[2] == "text" and r[0] == "PASS"]
                fb = [r for r in texts if r[3] in ("#000000", "#ffffff")]
                ok = bool(texts) and len(fb) == len(texts)
                print(f"  {G + 'PASS' if ok else R + 'FAIL'}{X} flat fallback {wm}: every passing text element resolved to #000000/#ffffff ({len(fb)}/{len(texts)})")
                fails += 0 if ok else 1
    print("\nSummary matrix (PASS/FAIL/WARN rows per scheme x waybar)")
    print(f"  {'scheme':18}" + "".join(f"{w:>18}" for w in wms))
    for sk in order:
        cells = ""
        for wm in wms:
            c = matrix[(sk, wm)]
            col = R if c["FAIL"] else G
            cells += col + f"{c['PASS']}/{c['FAIL']}/{c['WARN']}".rjust(18) + X
        print(f"  {sk:18}{cells}")
    print(f"\n{'FAILED: ' + str(fails) + ' problem(s)' if fails else 'all contrast checks passed'}")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
