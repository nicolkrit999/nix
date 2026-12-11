import importlib.util
import os
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time

SCRIPT = sys.argv[1]
spec = importlib.util.spec_from_file_location("sfw", SCRIPT)
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

GID = os.getgid()
SCRATCH = tempfile.mkdtemp(prefix="sfw-test-")
ROWS = []


def row(name, ok, detail=""):
    ROWS.append(f"{'PASS' if ok else 'FAIL'}\t{name}\t{detail}".replace("\n", "~"))


def mode(p):
    return stat.S_IMODE(os.lstat(p).st_mode)


def touch(p, perm):
    open(p, "w").close()
    os.chmod(p, perm)


def scenario(name):
    d = os.path.join(SCRATCH, name)
    root = os.path.join(d, "root")
    os.makedirs(root)
    return d, root


def poll(cond, timeout=10.0):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        if cond():
            return True
        time.sleep(0.05)
    return cond()


def guarded(name, fn):
    try:
        fn()
    except Exception as e:
        row(name, False, f"{type(e).__name__}: {e}")


def odd_names_and_symlink():
    d, root = scenario("odd")
    outside = os.path.join(d, "outside")
    touch(outside, 0o600)
    os.symlink(outside, os.path.join(root, "link"))
    os.mkdir(os.path.join(root, "pre"))
    touch(os.path.join(root, "pre/old"), 0o600)
    w = m.Watcher(root, GID)
    w.start()
    try:
        idle = w.wait_idle()
        row("watcher goes idle after the initial scan", idle)
        row("initial scan repairs a pre-existing 0600 file to 0660",
            mode(root + "/pre/old") == 0o660, oct(mode(root + "/pre/old")))
        names = ["a b", "nl\nx", "éè 日本", "-dash", "tab\there"]
        for n in names:
            touch(os.path.join(root, n), 0o600)
        w.wait_idle()
        bad = [n for n in names if mode(os.path.join(root, n)) != 0o660]
        row("odd filenames (space, newline, tab, non-ASCII, leading dash) end 0660",
            not bad, f"not fixed: {bad!r}")
        row("symlink to an outside file: outside file mode unchanged",
            mode(outside) == 0o600, oct(mode(outside)))
        row("symlink itself is still a symlink to the outside file",
            os.path.islink(root + "/link") and os.readlink(root + "/link") == outside)
        link_new = os.path.join(root, "link2")
        os.symlink(outside, link_new)
        touch(os.path.join(root, "after-link"), 0o600)
        w.wait_idle()
        row("symlink created while running: outside file still untouched",
            mode(outside) == 0o600 and mode(root + "/after-link") == 0o660,
            f"outside={oct(mode(outside))}")
    finally:
        w.stop()


def stopped_control():
    d, root = scenario("control")
    w = m.Watcher(root, GID)
    w.start()
    w.wait_idle()
    w.stop()
    touch(root + "/late", 0o600)
    time.sleep(0.6)
    row("control: a stopped watcher leaves a new 0600 file alone",
        mode(root + "/late") == 0o600, oct(mode(root + "/late")))


def rename_and_overflow():
    d, root = scenario("rename")
    os.makedirs(root + "/d1/d2")
    touch(root + "/d1/d2/seed", 0o600)
    w = m.Watcher(root, GID)
    w.start()
    try:
        w.wait_idle()
        os.rename(root + "/d1", root + "/d9")
        w.wait_idle()
        touch(root + "/d9/d2/new", 0o600)
        w.wait_idle()
        row("dir rename with children: file created in a child afterwards is fixed",
            mode(root + "/d9/d2/new") == 0o660, oct(mode(root + "/d9/d2/new")))
        touch(root + "/pre-overflow", 0o600)
        w.handle_event(-1, m.IN_Q_OVERFLOW, 0, "")
        w.wait_idle()
        row("overflow fallback: a chmod'd file is repaired after IN_Q_OVERFLOW",
            mode(root + "/pre-overflow") == 0o660, oct(mode(root + "/pre-overflow")))
    finally:
        w.stop()


def burst():
    d, root = scenario("burst")
    os.makedirs(root + "/b/c")
    w = m.Watcher(root, GID)
    w.start()
    try:
        w.wait_idle()
        v0 = w.visits
        n = 3000
        for i in range(n):
            touch(f"{root}/b/c/f{i}", 0o600)
        idle = w.wait_idle(120)
        bad = [i for i in range(n) if mode(f"{root}/b/c/f{i}") != 0o660]
        row("burst of 3000 small files: all end 0660", idle and not bad,
            f"idle={idle} bad={len(bad)}")
        visits = w.visits - v0
        row("burst: visits is O(changed paths) (n <= visits < 3n)",
            n <= visits < 3 * n, f"visits={visits} files={n}")
    finally:
        w.stop()


def enospc():
    d, root = scenario("enospc")
    w = m.Watcher(root, GID, max_watches=2, rescan_interval=0.5)
    w.start()
    try:
        w.wait_idle()
        os.makedirs(root + "/x/y/z")
        touch(root + "/x/y/z/deep", 0o600)
        ok = poll(lambda: mode(root + "/x/y/z/deep") == 0o660, 15)
        row("ENOSPC fallback: limited flag set", w.limited is True)
        row("ENOSPC fallback: deep file repaired by the periodic rescan",
            ok, oct(mode(root + "/x/y/z/deep")))
    finally:
        w.stop()
    d, root = scenario("nolimit")
    w = m.Watcher(root, GID)
    w.start()
    try:
        w.wait_idle()
        os.makedirs(root + "/x/y")
        w.wait_idle()
        row("control: without max_watches the limited flag stays false", w.limited is False)
    finally:
        w.stop()


def modes():
    d, root = scenario("modes")
    w = m.Watcher(root, GID)
    w.start()
    try:
        w.wait_idle()
        touch(root + "/script.sh", 0o700)
        touch(root + "/plain", 0o600)
        touch(root + "/plain644", 0o644)
        touch(root + "/xo", 0o601)
        os.mkdir(root + "/sg")
        os.chmod(root + "/sg", 0o2700)
        os.mkdir(root + "/nosg")
        os.chmod(root + "/nosg", 0o700)
        w.wait_idle()
        row("file with owner exec bit gains g+x (0770)", mode(root + "/script.sh") == 0o770,
            oct(mode(root + "/script.sh")))
        row("exec bit kept on a file whose only x is other (0671 or wider)",
            mode(root + "/xo") & 0o010 == 0o010, oct(mode(root + "/xo")))
        row("plain files get g+rw but no x bit",
            mode(root + "/plain") == 0o660 and mode(root + "/plain644") == 0o664,
            f"{oct(mode(root + '/plain'))} {oct(mode(root + '/plain644'))}")
        row("setgid directory keeps its setgid bit and gains g+rwx",
            mode(root + "/sg") == 0o2770, oct(mode(root + "/sg")))
        row("non-setgid directory gains g+rwx without gaining setgid",
            mode(root + "/nosg") == 0o770, oct(mode(root + "/nosg")))
    finally:
        w.stop()


def cli():
    d, root = scenario("cli")
    touch(root + "/pre", 0o600)
    p = subprocess.Popen([sys.executable, "-I", SCRIPT, root, "nogroup-needed", "--gid", str(GID),
                          "--debounce", "0.1"], stderr=subprocess.PIPE)
    try:
        started = poll(lambda: mode(root + "/pre") == 0o660, 10)
        row("CLI: starts and repairs the pre-existing file", started, oct(mode(root + "/pre")))
        touch(root + "/new file", 0o600)
        fixed = poll(lambda: mode(root + "/new file") == 0o660, 5)
        row("CLI: new file fixed within 5 s", fixed, oct(mode(root + "/new file")))
        p.send_signal(signal.SIGTERM)
        try:
            rc = p.wait(timeout=10)
        except subprocess.TimeoutExpired:
            p.kill()
            rc = "timeout"
        row("CLI: SIGTERM exits cleanly with status 0", rc == 0, f"rc={rc}")
        err = p.stderr.read().decode(errors="replace")
        row("CLI: no traceback on stderr", "Traceback" not in err, err[-300:])
    finally:
        if p.poll() is None:
            p.kill()


try:
    for name, fn in [
        ("odd names / symlink", odd_names_and_symlink),
        ("stopped control", stopped_control),
        ("rename / overflow", rename_and_overflow),
        ("burst", burst),
        ("enospc", enospc),
        ("modes", modes),
        ("cli", cli),
    ]:
        guarded(f"scenario {name} ran", fn)
finally:
    shutil.rmtree(SCRATCH, ignore_errors=True)
print("\n".join(ROWS))
