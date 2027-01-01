import ctypes
import fcntl
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

SHELF_DIR, POPUP, PLUGIN = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
SOURCE = SHELF_DIR / "shelf.py"

failures = []
total = 0
root = Path(tempfile.mkdtemp(prefix="wsh-"))


def check(name, got, want):
    global total
    total += 1
    ok = got == want
    print(f"  {'PASS' if ok else 'FAIL'} {name}" + ("" if ok else f": want {want!r}, got {got!r}"))
    if not ok:
        failures.append(name)


spec = importlib.util.spec_from_file_location("shelf", SOURCE)
shelf = importlib.util.module_from_spec(spec)
spec.loader.exec_module(shelf)

NOW = 1_800_000_000.0
DAY = 86400


def fresh_state():
    home = Path(tempfile.mkdtemp(dir=root))
    os.environ["XDG_STATE_HOME"] = str(home)
    return home / "waybar-shelf"


def files(*names, directory=False):
    base = Path(tempfile.mkdtemp(dir=root))
    paths = []
    for name in names:
        path = os.path.join(str(base), name)
        os.mkdir(path) if directory else open(path, "w").close()
        paths.append(path)
    return paths


def names(entries):
    return [shelf.name_of(e["uri"]) for e in entries]


def uris(*paths):
    return [shelf.uri_of(p) for p in paths]


def section(title):
    print(title)


def uri_checks():
    section("file URIs and odd names")
    odd = ["a b.txt", "c#1.txt", "50%.txt", "q?x=1.txt", "ünïcode ✓.txt", "it's \"q\".txt", "new\nline.txt",
           os.fsdecode(b"bad\xff.bin")]
    for name in odd:
        path = "/tmp/x/" + name
        uri = shelf.uri_of(path)
        check(f"round trip {name!r}", (shelf.path_of(uri), uri.isascii(), " " in uri or "#" in uri or "?" in uri or "\n" in uri),
              (path, True, False))
    check("undecodable bytes give a printable label", shelf.name_of(shelf.uri_of("/tmp/" + odd[-1])), "bad\ufffd.bin")
    check("CRLF and blanks around a URI are ignored", shelf.path_of("  file:///tmp/a.txt\r\n"), "/tmp/a.txt")
    check("a trailing slash is the same path", shelf.path_of("file:///tmp/dir/"), "/tmp/dir")
    check("non-file and relative URIs are refused",
          [shelf.path_of(u) for u in ("https://example.org/a", "/tmp/a", "file:relative", "smb://h/s/a", "", "# comment")],
          [None] * 6)
    check("control: an accepted URI is not refused", shelf.path_of("file:///tmp/a%23b"), "/tmp/a#b")


def list_checks():
    section("add order and dedupe")
    fresh_state()
    first = files("b.txt", "A.txt", "c.txt")
    state = shelf.add(shelf.empty(), uris(*first), NOW)
    check("one drop is sorted by name, case folded", names(state["items"]), ["A.txt", "b.txt", "c.txt"])
    later = files("z.txt")
    shelf.add(state, uris(*later), NOW + 1)
    check("a later drop goes on top", names(state["items"]), ["z.txt", "A.txt", "b.txt", "c.txt"])
    shelf.pin(state, shelf.uri_of(first[2]), True)
    shelf.add(state, ["file://" + first[2] + "/"], NOW + 2)
    check("a held file dropped again (other spelling) moves to the top once and keeps its pin",
          (names(state["items"]), state["items"][0]["pinned"], state["items"][0]["added"]),
          (["c.txt", "z.txt", "A.txt", "b.txt"], True, NOW + 2))
    check("control: an unpinned file dropped again stays unpinned",
          shelf.add(state, uris(first[0]), NOW + 3)["items"][0]["pinned"], False)
    check("one drop naming a file twice holds it once",
          len(shelf.add(shelf.empty(), uris(first[0], first[0]) + ["file://" + first[0]], NOW)["items"]), 1)
    folder = files("shots.png", directory=True)
    state = shelf.add(shelf.empty(), uris(folder[0], first[0]), NOW)
    check("folders are marked as such", {shelf.name_of(i["uri"]): i["dir"] for i in state["items"]},
          {"shots.png": True, "b.txt": False})

    section("discard and restore")
    paths = files("a", "b", "c")
    state = shelf.add(shelf.empty(), uris(*paths), NOW)
    kept = [entry["uri"] for entry in state["removed"]]
    forgotten = shelf.forget({**state, "removed": list(state["removed"]), "undo": list(kept)}, kept, NOW + 2)
    check("Clear all empties Recently removed and Undo, not the shelf",
          (forgotten["removed"], forgotten["undo"], names(forgotten["items"])), ([], [], names(state["items"])))
    shelf.pin_all(state, uris(paths[0], paths[1]), True)
    check("bulk pin marks exactly the selected files",
          sorted(names([i for i in state["items"] if i["pinned"]])), sorted(names([{"uri": u} for u in uris(paths[0], paths[1])])))
    shelf.pin_all(state, uris(paths[0], paths[1]), False)
    check("bulk unpin clears them", [i for i in state["items"] if i["pinned"]], [])
    shelf.pin(state, shelf.uri_of(paths[0]), True)
    shelf.discard(state, uris(*paths), NOW + 1)
    check("drag out and Clear keep pinned files", (names(state["items"]), names(state["removed"])), (["a"], ["b", "c"]))
    shelf.discard(state, uris(paths[0]), NOW + 2, keep_pinned=False)
    check("the row button removes a pinned file, newest removal first",
          (names(state["items"]), names(state["removed"])), ([], ["a", "b", "c"]))
    shelf.restore(state, uris(paths[1]), NOW + 3)
    check("restore puts the entry back unpinned and drops it from removed",
          (names(state["items"]), state["items"][0]["pinned"], names(state["removed"])), (["b"], False, ["a", "c"]))
    shelf.add(state, uris(paths[0]), NOW + 4)
    check("adding a removed file takes it out of removed", names(state["removed"]), ["c"])
    state["removed"].append({"uri": shelf.uri_of(paths[1]), "at": NOW, "dir": False})
    shelf.restore(state, uris(paths[1]), NOW + 5)
    check("restoring a file already held does not duplicate it", names(state["items"]), ["a", "b"])
    shelf.restore(state, [e["uri"] for e in state["removed"]], NOW + 6)
    check("restore all empties removed", (sorted(names(state["items"])), state["removed"]), (["a", "b", "c"], []))
    check("originals are never touched", [os.path.exists(p) for p in paths], [True] * 3)

    section("pruning")

    def removed(*ages):
        return {"items": [], "removed": [{"uri": f"file:///p/{i}", "at": NOW - age, "dir": False} for i, age in enumerate(ages)]}

    got = shelf.prune(removed(0, 7 * DAY - 1, 7 * DAY, 7 * DAY + 1), NOW)
    check("removed entries expire after 7 days", names(got["removed"]), ["0", "1", "2"])
    got = shelf.prune(removed(*range(501)), NOW)
    check("removed keeps the newest 500", (len(got["removed"]), got["removed"][-1]["uri"]), (500, "file:///p/499"))
    old = {"items": [{"uri": f"file:///i/{i}", "pinned": False, "added": 0, "dir": False} for i in range(600)], "removed": []}
    check("held files never expire and are not capped", len(shelf.prune(old, NOW)["items"]), 600)

    section("items.json")
    directory = fresh_state()
    check("no file yet gives an empty shelf", shelf.load(NOW), shelf.empty())
    paths = files("a", os.fsdecode(b"n\xff"))
    shelf.update(shelf.add, uris(*paths), NOW)
    check("the saved list reads back", sorted(i["uri"] for i in shelf.load(NOW)["items"]), sorted(uris(*paths)))
    check("the directory is private and no temp file stays",
          (directory.stat().st_mode & 0o777, sorted(p.name for p in directory.iterdir())), (0o700, ["items.json", "lock"]))
    broken = (("not JSON", "{oops"), ("empty", ""), ("a list", "[]"), ("missing keys", "{}"),
              ("an entry without uri", '{"items":[{}],"removed":[]}'),
              ("a removal without time", '{"items":[],"removed":[{"uri":"file:///a"}]}'))
    for label, text in broken:
        directory = fresh_state()
        directory.mkdir()
        (directory / "items.json").write_text(text)
        try:
            got = shelf.load(NOW)
        except Exception as error:
            got = repr(error)
        bad = directory / "items.bad"
        check(f"{label}: empty shelf, the unreadable file is kept as items.bad",
              (got, bad.exists() and bad.read_text(), (directory / "items.json").exists()), (shelf.empty(), text, False))


def undo_checks():
    section("undo of the latest drag-out")
    fresh_state()
    paths = files("a", "b", "c", "d")
    a, b, c, d = uris(*paths)
    state = shelf.add(shelf.empty(), [a, b, c, d], NOW)
    shelf.pin(state, a, True)
    shelf.drag_out(state, [a, b, c], NOW + 1)
    check("a drag-out is undoable, without the pinned files", state["undo"], [b, c])
    shelf.discard(state, [d], NOW + 2)
    check("Clear and the row button do not set it", state["undo"], [b, c])
    shelf.undo(state, NOW + 3)
    check("undo puts exactly those back and out of Recently removed",
          (names(state["items"]), names(state["removed"]), state["undo"]), (["b", "c", "a"], ["d"], []))
    shelf.drag_out(state, [b], NOW + 4)
    shelf.drag_out(state, [c], NOW + 5)
    check("a new drag-out replaces it", state["undo"], [c])
    shelf.drag_out(state, [a], NOW + 6)
    check("a drag-out that removed nothing leaves nothing to undo", state["undo"], [])
    shelf.drag_out(shelf.add(state, [b], NOW + 7), [b], NOW + 8)
    shelf.add(state, [b], NOW + 9)
    check("a file that is back on the shelf is no longer counted", state["undo"], [])
    shelf.drag_out(state, [b], NOW + 10)
    check("nor one that expired from Recently removed", shelf.prune(state, NOW + 10 + 8 * DAY)["undo"], [])

    fresh_state()
    shelf.update(shelf.add, [a, b], NOW)
    check("the dragged command saves it for the next opening", (cli("dragged", a), shelf.load()["undo"]), (0, [a]))
    shelf.update(shelf.forget_undo)
    check("closing forgets it and keeps the removal", (shelf.load()["undo"], names(shelf.load()["removed"])), ([], ["a"]))
    directory = fresh_state()
    directory.mkdir()
    (directory / "items.json").write_text('{"items":[],"removed":[]}')
    check("a list saved without it still loads", (shelf.load(NOW), (directory / "items.bad").exists()),
          (shelf.empty(), False))


def filter_checks():
    section("categories and filter memory")
    samples = {"p.PNG": "Images", "v.mkv": "Videos", "s.flac": "Audio", "d.pdf": "Documents", "z.tar.zst": "Archives",
               "noext": "Various", "x.unknown": "Various"}
    for name, want in samples.items():
        check(f"{name} is {want}", shelf.category({"uri": shelf.uri_of("/t/" + name)}), want)
    check("a folder named like an image is Folders", shelf.category({"uri": "file:///t/x.png", "dir": True}), "Folders")
    items = [{"uri": f"file:///t/{n}", "added": 10} for n in ("a.zip", "b.png", "c.png", "d")]
    check("types held: only present ones, alphabetical with Various last, counted", shelf.types_held(items),
          [("Archives", 1), ("Images", 2), ("Various", 1)])
    check("shown: no filter shows all, a filter only its types",
          (len(shelf.shown(items, set())), names(shelf.shown(items, {"Images", "Archives"}))), (4, ["a.zip", "b.png", "c.png"]))
    check("the filter is remembered when nothing arrived", shelf.remembered_filter({"Images"}, items, 10), {"Images"})
    check("new files since closing reset the filter", shelf.remembered_filter({"Images"}, items, 9), set())
    check("a type that is gone leaves the filter", shelf.remembered_filter({"Images", "Videos"}, items, 11), {"Images"})


def selection_checks():
    section("selection and drag labels")
    order = list("abcde")
    click = shelf.click
    check("click selects one", click({"a", "b"}, None, order, "c"), ({"c"}, "c"))
    check("click on the only selected row clears", click({"c"}, "c", order, "c"), (set(), "c"))
    check("ctrl toggles on and off", (click({"a"}, "a", order, "c", ctrl=True), click({"a", "c"}, "c", order, "c", ctrl=True)),
          (({"a", "c"}, "c"), ({"a"}, "c")))
    check("shift selects the range from the anchor, both ways",
          (click(set(), "b", order, "d", shift=True), click(set(), "d", order, "b", shift=True)),
          (({"b", "c", "d"}, "b"), ({"b", "c", "d"}, "d")))
    check("ctrl+shift adds the range", click({"a"}, "c", order, "e", shift=True, ctrl=True), ({"a", "c", "d", "e"}, "c"))
    check("shift with an anchor that is not shown is a plain click", click({"a"}, "zz", order, "c", shift=True), ({"c"}, "c"))
    items = [{"uri": u} for u in "abc"]
    uri = lambda found: [i["uri"] for i in found]
    check("Drag/Clear act on the selection, else everything shown",
          (uri(shelf.target(items, {"b"})), uri(shelf.target(items, set()))), (["b"], ["a", "b", "c"]))
    check("dragging a selected row takes the selection", uri(shelf.dragged_by(items, {"a", "c"}, "c")), ["a", "c"])
    check("dragging another row takes only it", uri(shelf.dragged_by(items, {"a", "c"}, "b")), ["b"])
    check("drag labels", [shelf.drag_label(3, set(), set()), shelf.drag_label(3, {"Images"}, set()),
                          shelf.drag_label(2, {"Images"}, {"a"})], ["Drag all 3", "Drag these 3", "Drag 2 selected"])
    check("a dragged uri list is CRLF terminated", shelf.uri_list(["file:///a", "file:///b"]), b"file:///a\r\nfile:///b\r\n")


def stub(name, body):
    path = root / name
    path.write_text(f"#!{shutil.which('bash')}\n{body}\n")
    path.chmod(0o755)
    return str(path)


def clipboard_checks():
    section("paste (stubbed wl-paste)")
    good = stub("paste-good", r'''[[ "$*" == "--type text/uri-list" ]] || exit 64
printf '# comment\r\nfile:///t/a%%20b\r\nhttps://example.org/x\r\nfile:///t/c\n\n' ''')
    check("only the file URIs of the uri list", shelf.clipboard_uris(good), ["file:///t/a%20b", "file:///t/c"])
    check("no uri list on the clipboard gives nothing",
          shelf.clipboard_uris(stub("paste-none", "echo file:///t/a; exit 1")), [])
    check("a missing wl-paste gives nothing", shelf.clipboard_uris(str(root / "absent")), [])
    check("a hanging wl-paste is given up", shelf.clipboard_uris(stub("paste-hang", f"exec {shutil.which('sleep')} 30")), [])


def cli(*args, program=None, env=None):
    command = [program] if program else [sys.executable, "-I", str(SOURCE)]
    return subprocess.run([*command, *args], capture_output=True, env=env or os.environ, timeout=30).returncode


def cli_checks():
    section("command line (what the bar icon runs)")
    fresh_state()
    paths = files("one", "two")
    check("add URI... holds the files", (cli("add", *uris(*paths)), names(shelf.load()["items"])), (0, ["one", "two"]))
    shelf.update(shelf.pin, shelf.uri_of(paths[0]), True)
    check("dragged URI... moves the unpinned to removed and keeps the pinned",
          (cli("dragged", *uris(*paths)), names(shelf.load()["items"]), names(shelf.load()["removed"])), (0, ["one"], ["two"]))
    check("usage errors exit 2", [cli(), cli("add"), cli("bogus")], [2, 2, 2])

    section("concurrent writers")
    directory = fresh_state()
    directory.mkdir()
    with open(directory / "lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        waiting = subprocess.Popen([sys.executable, "-I", str(SOURCE), "add", "file:///t/held"])
        try:
            waiting.wait(timeout=1.5)
        except subprocess.TimeoutExpired:
            pass
        check("a writer waits while the lock is held", (waiting.poll(), (directory / "items.json").exists()), (None, False))
    check("and writes once it is free", (waiting.wait(timeout=30), len(shelf.load()["items"])), (0, 1))
    fresh_state()
    writers = [subprocess.Popen([sys.executable, "-I", str(SOURCE), "add", f"file:///t/{i}"]) for i in range(40)]
    codes = {w.wait(timeout=60) for w in writers}
    check("40 parallel adds lose nothing", (codes, len(shelf.load()["items"])), ({0}, 40))


def cross_file_checks():
    section("shelf.c against shelf.py")
    c = (SHELF_DIR / "shelf.c").read_text()

    def found(pattern):
        match = re.search(pattern, c)
        return match[1] if match else None

    check("the mime type marking our own drags", found(r'#define OWN_TARGET "([^"]+)"'), shelf.OWN_MIME)
    fresh_state()
    check("the state directory name", found(r'g_build_filename\(g_get_user_state_dir\(\), "([^"]+)"'), shelf.state_dir().name)
    check("the list file name", '"items.json"' in c, True)
    check("the monitor position file name", found(r'g_get_user_runtime_dir\(\), "([^"]+)"'), shelf.monitor_file().name)
    check("the actions the icon reports are CLI commands",
          sorted(set(re.findall(r'report\(s, "([a-z]+)"', c))), ["add", "dragged"])


def built_checks():
    section("built packages")
    check("the CFFI module compiles (-Werror)", bool(PLUGIN) and (Path(PLUGIN) / "lib/libwaybar-shelf.so").is_file(), True)
    if PLUGIN:
        try:
            lib = ctypes.CDLL(str(Path(PLUGIN) / "lib/libwaybar-shelf.so"))
            got = (ctypes.c_size_t.in_dll(lib, "wbcffi_version").value, all(hasattr(lib, f) for f in ("wbcffi_init", "wbcffi_deinit")))
        except (OSError, ValueError) as error:
            got = repr(error)
        check("it loads and exports the waybar ABI 2 entry points", got, (2, True))
    binary = Path(POPUP or "/nonexistent") / "bin/waybar-shelf"
    check("the popup package builds", binary.is_file(), True)
    if not binary.is_file():
        return
    wrapper = binary.read_bytes()
    check("its wrapper points at control-center.py and the layer shell",
          (b"SHELF_SURFACE" in wrapper, b"CC_LAYER_SHELL" in wrapper), (True, True))
    fresh_state()
    env = {"XDG_STATE_HOME": os.environ["XDG_STATE_HOME"], "HOME": str(root)}
    check("the installed command adds files", (cli("add", "file:///t/built", program=str(binary), env=env),
                                              names(shelf.load()["items"])), (0, ["built"]))
    wrapped = binary.with_name(".waybar-shelf-wrapped")
    python = wrapped.read_text().splitlines()[0][2:] if wrapped.is_file() else ""
    check("its python has gi and cairo",
          bool(python) and subprocess.run([python, "-I", "-c", "import gi, cairo"]).returncode, 0)


try:
    for part in (uri_checks, list_checks, undo_checks, filter_checks, selection_checks, clipboard_checks, cli_checks,
                 cross_file_checks, built_checks):
        try:
            part()
        except Exception as error:
            check(f"{part.__name__} ran to the end", repr(error), None)
finally:
    shutil.rmtree(root, ignore_errors=True)

print(f"\n{'FAILED ' + str(len(failures)) + ' of ' + str(total) if failures else 'All ' + str(total) + ' checks passed.'}")
sys.exit(1 if failures else 0)
