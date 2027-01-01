"""Static checks of the host-font sources, each with mutated controls. Usage: assert_static.py <repo> <check>"""

import ast
import pathlib
import re
import sys

REPO = pathlib.Path(sys.argv[1])
GENERATOR = REPO / "modules/common/config/generate-nerd-families.py"
CASKS_FILE = REPO / "hosts/Krits-MacBook-Pro/local-packages.nix"

HARDCODED = re.compile(r"JetBrains ?Mono|nerd-fonts\.jetbrains|nerd-fonts\.\\?\"?jetbrains")
# Where the fallback is meant to be named: its global install and the SDDM themes, which keep their own font
ALLOWED = {
    "modules/nixos/toplevel/common-configuration-nixos.nix",
    "modules/nixos/services/sddm/sddm-astronaut.nix",
    "modules/nixos/services/sddm/sddm-pixie.nix",
}
FORBIDDEN_TEXT = ("--ignore-liveness", "--force", "collect-garbage", "--delete", "*")
FORBIDDEN_WORDS = {"gc", "rm", "nix-collect-garbage"}
FORBIDDEN_CALLS = {"unlink", "rmdir", "rmtree", "remove", "removedirs", "system", "popen", "Popen"}


def sources():
    out = {}
    for top in ("modules", "users", "hosts", "packages"):
        for path in sorted((REPO / top).rglob("*")):
            if path.suffix in (".nix", ".css") and path.is_file():
                out[str(path.relative_to(REPO))] = path.read_text()
    return out


def hardcoded(files):
    hits = []
    for name, text in files.items():
        if name in ALLOWED:
            continue
        for number, line in enumerate(text.splitlines(), 1):
            if line.lstrip().startswith(("#", "/*", "//")):
                continue
            if HARDCODED.search(line):
                hits.append(f"{name}:{number}: {line.strip()}")
    return hits


def unsafe_generator(source):
    """Reasons why the generator could delete more than the one path it has just fetched."""
    tree = ast.parse(source)
    bad = []
    docstrings = {
        id(node.body[0].value)
        for node in ast.walk(tree)
        if isinstance(node, (ast.Module, ast.FunctionDef))
        and node.body
        and isinstance(node.body[0], ast.Expr)
        and isinstance(node.body[0].value, ast.Constant)
    }
    for node in ast.walk(tree):
        if isinstance(node, ast.Constant) and isinstance(node.value, str) and id(node) not in docstrings:
            for text in FORBIDDEN_TEXT:
                if text in node.value:
                    bad.append(f"forbidden text {text!r}")
            if node.value in FORBIDDEN_WORDS:
                bad.append(f"forbidden word {node.value!r}")
        if isinstance(node, (ast.Import, ast.ImportFrom)):
            for alias in node.names:
                if alias.name in ("os", "shutil"):
                    bad.append(f"imports {alias.name}")
        if isinstance(node, ast.Call):
            name = getattr(node.func, "attr", getattr(node.func, "id", ""))
            if name in FORBIDDEN_CALLS:
                bad.append(f"calls {name}")
            if any(k.arg == "shell" for k in node.keywords):
                bad.append("uses a shell")

    def deletes(node):
        return [
            n for n in ast.walk(node)
            if isinstance(n, ast.List) and any(isinstance(e, ast.Constant) and e.value == "delete" for e in n.elts)
        ]

    found = deletes(tree)
    if len(found) != 1:
        return bad + [f"expected exactly one delete command, found {len(found)}"]
    words = [e.value if isinstance(e, ast.Constant) else f"${getattr(e, 'id', '?')}" for e in found[0].elts]
    if words != ["nix", "store", "delete", "$path"]:
        bad.append(f"delete command is {words}")
    guards = [
        n for n in ast.walk(tree)
        if isinstance(n, ast.If)
        and ast.unparse(n.test) == "not present_before"
        and any(deletes(s) for s in n.body)
    ]
    if not guards:
        bad.append("delete is not guarded by 'not present_before'")
    assigned = [
        ast.unparse(n.value) for n in ast.walk(tree)
        if isinstance(n, ast.Assign) and any(getattr(t, "id", "") == "present_before" for t in n.targets)
    ]
    if assigned != ["is_valid(path)"]:
        bad.append(f"present_before is assigned from {assigned}")
    else:
        order = source.find("present_before = is_valid(path)"), source.find('run("nix", "build"')
        if not 0 <= order[0] < order[1]:
            bad.append("validity is not read before the build")
    return bad


def fail(message):
    print(f"FAIL: {message}")
    sys.exit(0)


check = sys.argv[2]
if check == "no-hardcoded-font":
    hits = hardcoded(sources())
    if hits:
        fail("fallback font named outside the allow-list: " + " | ".join(hits[:10]))
    for planted in ('family = "JetBrainsMono Nerd Font";', "home.packages = [ pkgs.nerd-fonts.jetbrains-mono ];"):
        if not hardcoded({"modules/x.nix": planted}):
            fail(f"control: {planted!r} not detected")
    if not ALLOWED <= set(sources()):
        fail("allow-list names a file that does not exist")
elif check == "mac-casks-follow":
    text = CASKS_FILE.read_text()
    if "resolvedFont.casks" not in text or re.search(r'"font-[a-z0-9-]*nerd-font"', text):
        fail("Mac casks do not come from resolvedFont.casks")
elif check == "generator-safe":
    source = GENERATOR.read_text()
    bad = unsafe_generator(source)
    if bad:
        fail("; ".join(bad))
    mutants = {
        "ignore-liveness": ('"delete", path]', '"delete", "--ignore-liveness", path]'),
        "garbage collection": ('"delete", path]', '"delete", path] and run("nix", "store", "gc") and ["x"]'),
        "no guard": ("if not present_before:", "if True:"),
        "guard after build": ("present_before = is_valid(path)", "present_before = False"),
        "wildcard": ('"delete", path]', '"delete", path + "*"]'),
    }
    for label, (old, new) in mutants.items():
        if old not in source:
            fail(f"control {label}: anchor missing")
        if not unsafe_generator(source.replace(old, new)):
            fail(f"control {label}: not detected")
else:
    fail(f"unknown check {check}")
print("ok")
