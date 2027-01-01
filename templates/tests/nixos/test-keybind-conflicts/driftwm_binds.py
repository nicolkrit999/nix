import json
import re
import sys
from pathlib import Path

data = json.loads(Path(sys.argv[1]).read_text())
src = Path(data["src"]) / "src/config"

# Upstream actions the repo deliberately leaves without a key (mouse still works).
DROPPED = {"maximize-window"}
MODS = {"m": "super", "m_shift": "shift+super", "m_ctrl": "ctrl+super", "m_ctrl_shift": "ctrl+shift+super",
        "m_alt": "alt+super", "cyc": "alt", "cyc_shift": "alt+shift", "Modifiers::EMPTY": ""}
ALIASES = {"mod": "super", "logo": "super", "control": "ctrl"}
ACTION_NAMES = {"FitWindow": "maximize-window", "FitWindowSnapped": "maximize-window-snapped"}


def norm(combo):
    *mods, key = [p.strip().lower() for p in combo.split("+")]
    return "+".join(sorted(ALIASES.get(m, m) for m in mods) + [key])


def kebab(name):
    return ACTION_NAMES.get(name, re.sub(r"(?<!^)(?=[A-Z])", "-", name).lower())


def upstream_defaults():
    text = (src / "defaults.rs").read_text()
    text = text[text.index("fn default_bindings"):]
    text = text[:text.index("\nfn ", 10)] if "\nfn " in text[10:] else text
    found = {}
    pattern = re.compile(
        r"modifiers:\s*(Modifiers\s*\{[^}]*\}|[\w:]+)(?:\.clone\(\))?,\s*sym:\s*Keysym::from\(keysyms::KEY_(\w+)\),"
        r"\s*\},\s*Action::(\w+)([^\n]*)")
    for mods, key, action, rest in pattern.findall(text):
        if mods.startswith("Modifiers"):
            mods = "+".join(re.findall(r"(\w+):\s*true", mods) + (["super"] if "..m.clone()" in mods else []))
        else:
            mods = MODS[mods]
        arg = re.search(r'Direction::(\w+)|"(.*)"|backward:\s*(\w+)', rest)
        direction, string, backward = arg.groups() if arg else (None, None, None)
        word = direction.lower() if direction else string
        if backward:
            word = "backward" if backward == "true" else "forward"
        found[norm((mods + "+" if mods else "") + key)] = f"{kebab(action)} {word}" if word else kebab(action)
    return found, text.count("keysyms::KEY_")


def effective(defaults, binds):
    out = dict(defaults)
    for combo, action in binds.items():
        if action == "none":
            out.pop(norm(combo), None)
        else:
            out[norm(combo)] = action
    return out


def is_program(action):
    return action.split(" ")[0] in ("exec", "spawn", "spawn-locked", "exec-terminal", "exec-launcher")


def lost_actions(defaults, binds):
    have = set(effective(defaults, binds).values())
    return sorted({a for a in defaults.values() if not is_program(a)} - have - DROPPED)


def stock_apps(defaults, binds):
    return sorted(c for c, a in effective(defaults, binds).items() if a == "exec-launcher" or "swaylock" in a)


def unknown_actions(binds, names):
    return sorted(f"{c}={a}" for c, a in binds.items() if a != "none" and a.split(" ")[0] not in names)


def duplicates(binds):
    seen = [norm(c) for c in binds]
    return sorted({c for c in seen if seen.count(c) > 1})


def locked_outside_media(binds):
    return sorted(c for c, a in binds.items() if a.startswith("spawn-locked ") and not c.startswith("XF86"))


def unlocked_media(binds):
    return sorted(c for c, a in binds.items() if c.startswith("XF86") and not a.startswith("spawn-locked "))


def check(name, got, want):
    print(f"{name}\t" + ("ok" if got == want else f"FAIL: want {want!r}, got {got!r}"))


defaults, total = upstream_defaults()
parser = (src / "parse.rs").read_text()
body = parser[parser.index("pub fn parse_action"):]
body = body[:body.index("\n}\n")]
names = {n for arm in re.findall(r'^        ((?:"[a-z-]+"(?: \| )?)+) =>', body, re.M) for n in re.findall(r'"([a-z-]+)"', arm)}

check("upstream defaults parsed completely from defaults.rs", (len(defaults) == total, total > 60), (True, True))
check("upstream action names parsed from parse.rs", {"exec", "spawn", "spawn-locked", "close-window", "quit", "reload-config"} <= names, True)
variants = data["variants"]
check("driftwm is evaluated on both fixture hosts", {"fixture-driftwm", "fixture-driftwm-tools"} <= variants.keys(), True)
for variant, v in sorted(variants.items()):
    binds = v["binds"]
    check(f"[{variant}] driftwm: no two of our binds collide after normalisation", duplicates(binds), [])
    check(f"[{variant}] driftwm: every upstream window/canvas action keeps a key", lost_actions(defaults, binds), [])
    check(f"[{variant}] driftwm: upstream launcher and swaylock keys are gone", stock_apps(defaults, binds), [])
    check(f"[{variant}] driftwm: every action name is one upstream parses", unknown_actions(binds, names), [])
    check(f"[{variant}] driftwm: only XF86 media keys work on the lock screen", locked_outside_media(binds), [])
    check(f"[{variant}] driftwm: every bound XF86 key works on the lock screen", unlocked_media(binds), [])
    check(f"[{variant}] driftwm: the build validates the config (checkConfig)", v["checkConfig"], True)

sample = variants.get("fixture-driftwm-tools", {"binds": {}})["binds"]
drop = lambda key: {c: a for c, a in sample.items() if c != key}
check("control: an upstream action whose new key is removed is reported", "home-toggle" in lost_actions(defaults, drop("mod+h")), True)
check("control: without the 'none' entries the stock launcher and lock come back", stock_apps(defaults, {c: a for c, a in sample.items() if a != "none"}), ["super+d", "super+l"])
check("control: a case and modifier-order duplicate is reported", duplicates({"mod+shift+e": "a", "shift+super+E": "b"}), ["shift+super+e"])
check("control: an unknown action is reported", unknown_actions({"mod+y": "fit-screen"}, names), ["mod+y=fit-screen"])
check("control: a locked non-media key is reported", locked_outside_media({"mod+y": "spawn-locked x"}), ["mod+y"])
