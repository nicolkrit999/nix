import fcntl
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

PANEL, AIRPLANE, CALENDAR_PY, CENTER_PY, SHELF_PY = sys.argv[1:6]
POPUPS = ("calendar", "control-center", "shelf")
WINDOWS = ("performance", "volume", "network", "bluetooth")
MENU = "airplane-menu"
PANELS = (*POPUPS, "notifications", *WINDOWS, MENU)

failures = []
total = 0
root = Path(tempfile.mkdtemp(prefix="wpn-"))
stubs, tools = root / "stubs", root / "tools"
stubs.mkdir()
tools.mkdir()
worlds = []


def check(name, got, want):
    global total
    total += 1
    ok = got == want
    print(f"  {'PASS' if ok else 'FAIL'} {name}" + ("" if ok else f": want {want!r}, got {got!r}"))
    if not ok:
        failures.append(name)


# Only these real tools are on PATH: no busctl, swaync-client or vicinae of the session.
for tool in ("bash", "env", "mkdir", "rm", "sleep", "touch", "setsid", "pkill", "flock"):
    (tools / tool).symlink_to(shutil.which(tool))
BASH = str(tools / "bash")
(tools / "cat").write_text(f'#!{BASH}\n[[ -e $W/slow-stat && $1 == /proc/*/stat ]] && sleep 0.3\nexec -a cat {shutil.which("cat")} "$@"\n')
(tools / "cat").chmod(0o755)


def stub(name, body):
    path = stubs / name
    path.write_text(f"#!{BASH}\n{body}\n")
    path.chmod(0o755)
    return str(path)


def from_source(path, pattern):
    return re.search(pattern, Path(path).read_text())[1]


APPS = {"calendar": from_source(CALENDAR_PY, r'APP_ID = "([^"]+)"'),
        "control-center": from_source(CENTER_PY, r'APP_ID = "([^"]+)"'),
        "shelf": from_source(SHELF_PY, r'APP_ID = "([^"]+)"')}
ACTIONS = {"calendar": from_source(CALENDAR_PY, r'SimpleAction\.new\("([^"]+)"'),
           "control-center": from_source(CENTER_PY, r'SimpleAction\.new\("([^"]+)"'),
           "shelf": from_source(SHELF_PY, r'SimpleAction\.new\("([^"]+)"')}
arms = "\n".join(f'"{app} /{app.replace(".", "/")}") p={p}; close={ACTIONS[p]} ;;' for p, app in APPS.items())

stub("busctl", f'''bad() {{ echo "busctl $*" >>"$W/bad"; exit 64; }}
[[ $1 == --user && $2 == call && $5 == org.freedesktop.Application ]] || bad "$*"
case "$3 $4" in
{arms}
*) bad "$*" ;;
esac
[[ -e $W/resident-$p ]] && kill -0 "$(<"$W/resident-$p")" 2>/dev/null || exit 1
case "${{*:6}}" in
"Activate a{{sv}} 0") if [[ -e $W/open-$p ]]; then rm "$W/open-$p"; else touch "$W/open-$p"; fi ;;
"ActivateAction sava{{sv}} $close 0 0") rm -f "$W/open-$p" ;;
*) bad "$*" ;;
esac''')
# Like the real popup it stays resident, so killing it takes its window along.
RESIDENT = 'echo $$ >"$W/resident-$1"; echo $$ >>"$W/popups"; touch "$W/open-$1"; exec sleep 120 </dev/null >/dev/null 2>&1'
stub("popup-start", f'echo "$1" >>"$W/started-$1"; {RESIDENT}')
stub("swaync-client", '''[[ -e $W/swaync-down ]] && exit 1
[[ -e $W/swaync-slow ]] && sleep 0.3
if [[ -e $W/swaync-lingers && $1 == -t ]]; then sleep 120 >/dev/null 2>&1 & echo $! >>"$W/lingering"; fi
case "$*" in
"-cp -sw") rm -f "$W/open-notifications" ;;
"-t -sw") if [[ -e $W/open-notifications ]]; then rm "$W/open-notifications"; else touch "$W/open-notifications"; fi ;;
*) echo "swaync-client $*" >>"$W/bad"; exit 64 ;;
esac''')
stub("vicinae", '''case $1 in
dmenu)
  echo $$ >>"$W/menu-clients"
  for ((i = 0; i < 600; i++)); do [[ -e $W/vicinae-close-$$ ]] && exit 1; sleep 0.05; done
  exit 1 ;;
close)
  echo close >>"$W/vicinae-closed"
  [[ -f $W/menu-clients ]] && while read -r pid; do touch "$W/vicinae-close-$pid"; done <"$W/menu-clients"
  exit 0 ;;
*) echo "vicinae $*" >>"$W/bad"; exit 64 ;;
esac''')
for name in ("nmcli", "rfkill", "notify-send", "hyprctl"):
    stub(name, f'echo "{name} $*" >>"$W/bad"; exit 64')
WINDOW = stub("window", 'echo $$ >>"$W/spawned-$1"; exec sleep 120')
TERMINAL = stub("terminal", '[[ $1 == -e ]] || exit 64\nshift\n"$@"\n:')
PANEL_RUN = [BASH, "-euo", "pipefail", PANEL]
# Started things that stay busy until the case creates $W/go, so no case depends on timing.
HOLD = 'for ((i = 0; i < 1500; i++)); do [[ -e $W/go ]] && break; sleep 0.02; done'
SLOW = stub("slow-launcher", f'[[ $1 == -e ]] || exit 64\nshift\necho $$ >>"$W/launchers"\n{HOLD}\n"$@"\n:')
HANDOFF = stub("handoff-launcher", f'''[[ $1 == -e ]] || exit 64
shift
setsid -f "{BASH}" -c 'echo $$ >>"$W/launchers"; {HOLD}; "$@"; :' late "$@"''')
SLOW_POPUP = stub("slow-popup", f'echo $$ >>"$W/starting-$1"\n{HOLD}\n{RESIDENT}')
MENU_CMD = stub(MENU, f'echo $$ >>"$W/spawned-{MENU}"; exec "{BASH}" -euo pipefail "{AIRPLANE}" pick')


def command(panel):
    """What the bar passes after `toggle <panel>`."""
    if panel in POPUPS:
        return [str(stubs / "popup-start"), panel]
    if panel == "notifications":
        return []
    run = [*PANEL_RUN, "run", panel, MENU_CMD if panel == MENU else WINDOW]
    if panel == "performance":
        return [TERMINAL, "-e", *run, panel]
    return run if panel == MENU else [*run, panel]


def delayed(panel, launcher=SLOW):
    """What the bar passes after `toggle <panel>`, with the start held back."""
    if panel in POPUPS:
        return [SLOW_POPUP, panel]
    run = [*PANEL_RUN, "run", panel, MENU_CMD if panel == MENU else WINDOW]
    return [launcher, "-e", *run, *([] if panel == MENU else [panel])]


def alive(pid):
    try:
        return Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[0] not in ("Z", "X")
    except OSError:
        return False


def started_at(pid):
    return Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[19]


def wait(predicate, timeout=10.0, shorten=True):
    # A broken script fails most pairs: stop waiting long so the report still lands inside the test timeout.
    end = time.monotonic() + (min(timeout, 0.3) if shorten and len(failures) >= 5 else timeout)
    while not predicate():
        if time.monotonic() > end:
            return False
        time.sleep(0.01)
    return True


class World:
    def __init__(self):
        self.dir = Path(tempfile.mkdtemp(dir=root))
        self.state = self.dir / "runtime" / "waybar-panel"
        (self.dir / "runtime").mkdir()
        self.env = {"PATH": f"{stubs}:{tools}", "W": str(self.dir), "HOME": str(self.dir),
                    "XDG_RUNTIME_DIR": str(self.dir / "runtime"),
                    "DBUS_SESSION_BUS_ADDRESS": "unix:path=/nonexistent"}
        self.own = []
        worlds.append(self)

    def panel(self, *args):
        proc = self.start(*args)
        # A cold popup start becomes the resident process and never exits: it is done once it is up.
        popup = args[1] if args[:1] == ("toggle",) and args[1] in POPUPS else None
        wait(lambda: proc.poll() is not None or (popup and self.resident(popup) == proc.pid),
             3 if len(failures) >= 5 else 10, shorten=False)
        if proc.poll() is not None:
            return proc.returncode
        return 0 if popup and self.resident(popup) == proc.pid else 124

    def start(self, *args):
        proc = subprocess.Popen([*PANEL_RUN, *args], env=self.env, stdin=subprocess.DEVNULL,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.own.append(proc)
        return proc

    def resident(self, popup):
        pids = self.pids(f"resident-{popup}")
        return pids[0] if pids and alive(pids[0]) else None

    def lock_free(self):
        with open(self.state / "lock", "a") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                return False
            return True

    def notes(self):
        return sorted(p.name for p in self.state.iterdir() if p.name != "lock")

    def release(self):
        """Let everything held back go on, and give it time to open what it would."""
        (self.dir / "slow-stat").unlink(missing_ok=True)
        (self.dir / "go").touch()
        # A launcher may not have written its pid yet, so "nothing opens" needs the full wait.
        wait(lambda: bool(self.opened()), 1.0)
        time.sleep(0.3)
        return sorted(self.opened())

    def pids(self, name):
        path = self.dir / name
        return [int(line) for line in path.read_text().split()] if path.exists() else []

    def lines(self, name):
        path = self.dir / name
        return len(path.read_text().splitlines()) if path.exists() else 0

    def is_open(self, panel):
        if panel == "notifications":
            return (self.dir / f"open-{panel}").exists()
        if panel in POPUPS:
            return (self.dir / f"open-{panel}").exists() and self.resident(panel) is not None
        pids = self.pids(f"spawned-{panel}") + (self.pids("menu-clients") if panel == MENU else [])
        return any(map(alive, pids))

    def opened(self):
        return {p for p in PANELS if self.is_open(p)}

    def settled(self, *want):
        """The open panels once they reach want, or whatever stays open after the timeout."""
        wait(lambda: self.opened() == set(want), 3.0)
        return sorted(self.opened())

    def spawns(self, panel):
        if panel in POPUPS:
            return self.lines(f"started-{panel}")
        return len(self.pids(f"spawned-{panel}"))

    def toggle(self, panel):
        before = self.spawns(panel)
        was_open = self.is_open(panel)
        rc = self.panel("toggle", panel, *command(panel))
        if rc == 0 and not was_open and panel in (*WINDOWS, MENU):
            wait(lambda: self.spawns(panel) > before and (panel != MENU or self.pids("menu-clients"))
                 and self.is_open(panel))
        return rc

    def open_all(self):
        """Every panel at once, around toggle, which would not allow it."""
        for p in POPUPS:
            self.foreign(str(stubs / "popup-start"), p)
        (self.dir / "open-notifications").touch()
        self.state.mkdir(exist_ok=True)
        for p in (*WINDOWS, MENU):
            (self.state / p).touch()
        for p in (*WINDOWS, MENU):
            cmd = [*PANEL_RUN, "run", p, MENU_CMD] if p == MENU else [*PANEL_RUN, "run", p, WINDOW, p]
            self.own.append(subprocess.Popen(cmd, env=self.env, stdin=subprocess.DEVNULL,
                                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
        wait(lambda: self.opened() == set(PANELS) and self.pids("menu-clients"))

    def foreign(self, *cmd):
        proc = subprocess.Popen(cmd, env=self.env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL)
        self.own.append(proc)
        return proc

    def end(self):
        for path in self.dir.glob("vicinae-close-*"):
            path.unlink()
        for name in [f"spawned-{p}" for p in (*WINDOWS, MENU)] + [f"starting-{p}" for p in POPUPS] + [
                "menu-clients", "launchers", "lingering", "popups"]:
            for pid in self.pids(name):
                if alive(pid):
                    os.kill(pid, signal.SIGKILL)
        for proc in self.own:
            proc.kill()
            proc.wait()


def scenario(section):
    print(section.__doc__)
    try:
        section()
    except Exception as error:
        check(f"{section.__name__} ran to the end", repr(error), None)


def controls():
    """controls"""
    env = World().env
    for name in ("busctl", "swaync-client", "vicinae"):
        check(f"control: {name} resolves to the stub", shutil.which(name, path=env["PATH"]), str(stubs / name))
    check("control: the three popups have different bus names", len(set(APPS.values())), 3)
    w = World()
    w.open_all()
    check("control: the detector sees all nine panels open at once", sorted(w.opened()), sorted(PANELS))


def pairs():
    """every ordered pair of panels"""
    for a in PANELS:
        for b in PANELS:
            w = World()
            rc = w.toggle(a)
            first = w.settled(a)
            rc += w.toggle(b)
            if a != b:
                check(f"{a} open, toggle {b}: only {b}", (rc, first, w.settled(b)), (0, [a], [b]))
            else:
                after = w.settled()
                time.sleep(0.1)
                check(f"{a} toggled twice: nothing open, never a second copy",
                      (rc, first, after, w.spawns(a)), (0, [a], [], 0 if a == "notifications" else 1))
                rc = w.toggle(a)
                check(f"{a} toggled a third time opens it again", (rc, w.settled(a)), (0, [a]))
            w.end()


def popups():
    """resident popups"""
    for p in POPUPS:
        w = World()
        w.toggle(p)
        w.toggle(p)
        w.toggle(p)
        check(f"{p}: a resident popup is reopened over D-Bus, not started again",
              (w.settled(p), w.spawns(p)), ([p], 1))
        w.toggle("notifications")
        check(f"{p}: closed by another panel it stays resident and closed",
              (w.settled("notifications"), (w.dir / f"resident-{p}").exists()), (["notifications"], True))


def closing():
    """close and close NAME"""
    for keep in (None, *PANELS):
        w = World()
        w.open_all()
        rc = w.panel("close", *([keep] if keep else []))
        want = [keep] if keep else []
        check(f"close {keep or ''} leaves {keep or 'nothing'} open", (rc, w.settled(*want)), (0, want))
        if keep == MENU:
            check("close airplane-menu does not close vicinae", w.lines("vicinae-closed"), 0)
        if keep is None:
            check("closing the airplane list closes vicinae and drops every pid file",
                  (w.lines("vicinae-closed") > 0, w.notes()), (True, []))
        w.end()
    w = World()
    check("close with nothing open succeeds and leaves vicinae alone",
          (w.panel("close"), w.settled(), w.lines("vicinae-closed")), (0, [], 0))
    w = World()
    (w.dir / "swaync-down").touch()
    rc = w.toggle("volume")
    check("with swaync and the popups not running, toggle still opens", (rc, w.settled("volume")), (0, ["volume"]))
    w.end()


def closed_by_user():
    """a window the user closed"""
    for p in (*WINDOWS, MENU):
        w = World()
        w.toggle(p)
        for pid in w.pids(f"spawned-{p}") + (w.pids("menu-clients") if p == MENU else []):
            os.kill(pid, signal.SIGKILL)
        gone = w.settled()
        w.toggle(p)
        check(f"{p}: closed by hand, the next toggle opens it", (gone, w.settled(p), w.spawns(p)), ([], [p], 2))
        w.end()


def stale():
    """stale and broken pid files"""
    for p in (*WINDOWS, MENU):
        w = World()
        w.state.mkdir()
        victim = w.foreign(str(tools / "sleep"), "120")
        (w.state / p).write_text(f"{victim.pid} {int(started_at(victim.pid)) + 1}\n")
        rc = w.panel("close")
        check(f"{p}: close spares a reused pid and drops the stale file",
              (rc, victim.poll(), (w.state / p).exists()), (0, None, False))
        (w.state / p).write_text(f"{victim.pid} 1\n")
        rc = w.toggle(p)
        check(f"{p}: a stale file does not count as open, toggle opens and spares the process",
              (rc, w.settled(p), victim.poll()), (0, [p], None))
        w.end()
        w = World()
        w.state.mkdir()
        victim = w.foreign(str(tools / "sleep"), "120")
        (w.state / p).write_text(f"{victim.pid} {started_at(victim.pid)}\n")
        rc = w.panel("close")
        check(f"control: {p}: with the right start time the noted process is closed",
              (rc, wait(lambda: victim.poll() is not None, 3.0)), (0, True))
        w.end()
    dead = subprocess.Popen([str(tools / "sleep"), "0"])
    dead.wait()
    for label, text in (("empty", ""), ("garbage", "not a pid\n"), ("dead process", f"{dead.pid} 1\n")):
        w = World()
        w.state.mkdir()
        for p in (*WINDOWS, MENU):
            (w.state / p).write_text(text)
        check(f"{label} pid files: close succeeds and removes them",
              (w.panel("close"), w.notes(), w.lines("vicinae-closed")), (0, [], 0))


def foreign():
    """processes and lists the bar did not open"""
    w = World()
    others = [w.foreign(WINDOW, p) for p in WINDOWS]
    menu = w.foreign(str(stubs / "vicinae"), "dmenu")
    wait(lambda: len([p for p in others if p.poll() is None]) == 4 and w.pids("menu-clients"))
    codes = [w.panel("close")]
    for p in (*WINDOWS, *WINDOWS, *POPUPS, "notifications"):
        codes.append(w.panel("toggle", p, *command(p)))
    codes.append(w.panel("close"))
    time.sleep(0.3)
    check("windows the user opened survive every toggle and close",
          (set(codes), [p.poll() for p in others]), ({0}, [None] * 4))
    check("a vicinae list the bar did not open is left alone", (menu.poll(), w.lines("vicinae-closed")), (None, 0))
    w.end()


def starting():
    """windows and lists that are still starting"""
    openers = (*WINDOWS, MENU)
    for i, p in enumerate(openers):
        q = openers[(i + 1) % len(openers)]
        w = World()
        rc = w.panel("toggle", p, *delayed(p))
        check(f"control: {p}: a held back start opens once it goes on", (rc, w.release()), (0, [p]))
        w.end()
        for label, then, want in (("toggle again", ["toggle", p, *delayed(p)], []),
                                  (f"toggle {q}", ["toggle", q, *delayed(q)], [q]),
                                  ("toggle notifications", ["toggle", "notifications"], ["notifications"]),
                                  ("close", ["close"], []),
                                  (f"close {p}", ["close", p], [p])):
            w = World()
            rc = w.panel("toggle", p, *delayed(p))
            rc += w.panel(*then)
            check(f"{p} still starting, {label}: {want[0] if want else 'nothing'} opens",
                  (rc, w.release()), (0, want))
            w.end()
        w = World()
        rc = w.panel("toggle", p, *delayed(p, HANDOFF))
        wait(lambda: w.pids("launchers"))
        rc += w.panel("close")
        check(f"{p}: closed after its launcher handed over and exited, the late run opens nothing",
              (rc, w.release(), w.notes()), (0, [], []))
        w.end()
    w = World()
    check("run without a note from toggle starts nothing",
          (w.panel("run", "volume", WINDOW, "volume"), w.spawns("volume"), w.notes()), (0, 0, []))


def closed_then_clicked():
    """the note a hand-closed window leaves behind"""
    for p in (*WINDOWS, MENU):
        other = "volume" if p != "volume" else "network"
        for label, then, want in (("toggle again", p, []), (f"toggle {other}", other, [other])):
            w = World()
            w.toggle(p)
            for pid in w.pids(f"spawned-{p}") + (w.pids("menu-clients") if p == MENU else []):
                os.kill(pid, signal.SIGKILL)
            w.settled()
            (w.dir / "slow-stat").touch()
            rc = w.panel("toggle", p, *delayed(p))
            rc += w.panel("toggle", then, *(delayed(then) if then != p else delayed(p)))
            check(f"{p} closed by hand, clicked and still starting, {label}: {want[0] if want else 'nothing'} opens",
                  (rc, w.release()), (0, want))
            w.end()


def starting_popups():
    """popups that are not on the bus yet"""
    for p in POPUPS:
        other = POPUPS[(POPUPS.index(p) + 1) % len(POPUPS)]
        for label, then, want in ((None, None, [p]), ("close", ["close"], []), (f"close {p}", ["close", p], [p]),
                                  ("toggle volume", ["toggle", "volume", *command("volume")], ["volume"]),
                                  ("toggle notifications", ["toggle", "notifications"], ["notifications"]),
                                  (f"toggle {other}", ["toggle", other, *command(other)], [other])):
            w = World()
            first = w.start("toggle", p, *delayed(p))
            wait(lambda: w.pids(f"starting-{p}"))
            rc = w.panel(*then) if then else 0
            if p not in want:
                wait(lambda: first.poll() is not None, 3.0)
            killed = first.poll() is not None
            (w.dir / "go").touch()
            wait(lambda: first.poll() is not None, 3.0)
            name = f"{p} still starting, {label}" if label else f"control: {p}: left alone, a slow start opens it"
            check(name, (rc, killed, w.settled(*want)), (0, p not in want, want))
            w.end()


def concurrent():
    """two clicks at once"""
    cases = (("volume", "volume"), ("performance", "performance"), ("volume", "network"), ("performance", "bluetooth"),
             ("airplane-menu", "volume"), ("volume", "calendar"), ("calendar", "control-center"),
             ("shelf", "volume"), ("shelf", "calendar"), ("shelf", "shelf"))
    for a, b in cases:
        w = World()
        # Every toggle passes swaync-client, so two unserialized ones overlap there.
        (w.dir / "swaync-slow").touch()
        clicks = {p: w.start("toggle", p, *command(p)) for p in (a, b)} if a != b else {
            i: w.start("toggle", a, *command(a)) for i in (1, 2)}
        # A cold popup start stays as the popup process.
        wait(lambda: all(c.poll() is not None or (p in POPUPS and w.resident(p) == c.pid) for p, c in clicks.items()))
        time.sleep(0.5)
        got = sorted(w.opened())
        if a == b:
            check(f"{a} clicked twice at once: the second closes the first", got, [])
        else:
            check(f"{a} and {b} clicked at once: exactly one of them open",
                  (len(got), set(got) <= {a, b}), (1, True))
        w.end()


def lock():
    """the lock is not inherited"""
    w = World()
    w.state.mkdir()
    holder = w.foreign(str(tools / "flock"), str(w.state / "lock"), str(tools / "sleep"), "120")
    check("control: a held lock is detected", (wait(lambda: not w.lock_free(), 3.0), holder.poll()), (True, None))
    for p in (*WINDOWS, MENU):
        w = World()
        w.panel("toggle", p, *delayed(p))
        held = w.lock_free()
        w.release()
        check(f"{p}: neither the launcher nor the opened process keeps the lock",
              (held, w.opened() == {p}, w.lock_free()), (True, True, True))
        w.end()
    for p in POPUPS:
        w = World()
        first = w.start("toggle", p, *delayed(p))
        wait(lambda: w.pids(f"starting-{p}"))
        check(f"{p}: the popup process started by toggle does not keep the lock",
              (first.poll(), w.lock_free()), (None, True))
        w.end()
    w = World()
    (w.dir / "swaync-lingers").touch()
    w.panel("toggle", "notifications")
    check("notifications: what swaync-client leaves running does not keep the lock",
          (any(map(alive, w.pids("lingering"))), w.lock_free()), (True, True))
    w.end()


def usage():
    """unknown arguments"""
    w = World()
    w.toggle("volume")
    check("unknown panel: exit 2 and the open panel stays",
          (w.panel("toggle", "bogus", WINDOW, "bogus"), w.settled("volume"), w.spawns("bogus")), (2, ["volume"], 0))
    check("unknown subcommand and no argument exit 2", (w.panel("bogus"), w.panel()), (2, 2))
    w.end()


try:
    for section in (controls, pairs, popups, closing, closed_by_user, stale, foreign, starting,
                    closed_then_clicked, starting_popups, concurrent, lock, usage):
        scenario(section)
    print("stubs")
    check("no stubbed tool was called in an unexpected way",
          [line for w in worlds if (w.dir / "bad").exists() for line in (w.dir / "bad").read_text().splitlines()][:5], [])
finally:
    for w in worlds:
        w.end()
    shutil.rmtree(root, ignore_errors=True)

print(f"\n{'FAILED ' + str(len(failures)) + ' of ' + str(total) if failures else 'All ' + str(total) + ' checks passed.'}")
sys.exit(1 if failures else 0)
