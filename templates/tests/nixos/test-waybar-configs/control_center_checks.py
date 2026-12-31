import importlib.util
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from unittest.mock import MagicMock, patch

SRC = sys.argv[1]
BLOCK_GI = "import runpy,sys; sys.modules['gi']=None; sys.argv=sys.argv[1:]; runpy.run_path(sys.argv[0], run_name='__main__')"

spec = importlib.util.spec_from_file_location("control_center", SRC)
cc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cc)

failures = []
total = 0
work = Path(tempfile.mkdtemp(prefix="wcc-"))


def check(name, got, want):
    global total
    total += 1
    ok = got == want
    print(f"  {'PASS' if ok else 'FAIL'} {name}" + ("" if ok else f": want {want!r}, got {got!r}"))
    if not ok:
        failures.append(name)


def supply(*devices):
    root = Path(tempfile.mkdtemp(dir=work))
    for i, files in enumerate(devices):
        dev = root / f"dev{i}"
        dev.mkdir()
        for k, v in files.items():
            (dev / k).write_text(f"{v}\n")
    return root


def bat(capacity, status="Discharging", **extra):
    return {"type": "Battery", "capacity": capacity, "status": status, **extra}


def fake_airplane(body):
    path = work / f"airplane{len(list(work.glob('airplane*')))}"
    path.write_text(f"#!/usr/bin/env bash\necho \"$*\" >>{path}.calls\n{body}\n")
    path.chmod(0o755)
    return path


def mode_bin(mode):
    return fake_airplane(f"echo '{{\"alt\":\"{mode}\"}}'")


def status(root, airplane=None):
    cfg = work / "cfg.json"
    cfg.write_text(json.dumps({"airplane": None if airplane is None else str(airplane)}))
    run = subprocess.run(
        [sys.executable, "-I", "-B", "-c", BLOCK_GI, SRC, "status", "--config", str(cfg)],
        capture_output=True, text=True, timeout=30, env={**os.environ, "CC_POWER_SUPPLY_DIR": str(root)},
    )
    try:
        return json.loads(run.stdout)
    except ValueError:
        return {"class": f"rc={run.returncode} {run.stderr.strip()[-300:]}"}


print("status (no display, gi blocked)")
blocked = subprocess.run([sys.executable, "-I", "-c", "import sys; sys.modules['gi']=None; import gi"], capture_output=True)
check("control: the gi blocker makes an import fail", blocked.returncode != 0, True)

out = status(supply(bat(80)))
check("80% discharging is normal", out.get("class"), "normal")
check("alt and class carry the same state", (out.get("alt"), out.get("class")), ("normal", "normal"))
check("text is the battery percentage, one space after the icon", out.get("text"), " 80%")
check("tooltip names the battery level", out.get("tooltip"), "Control center · Battery 80%")
for capacity, want in ((21, "normal"), (20, "low"), (6, "low"), (5, "critical"), (0, "critical")):
    out = status(supply(bat(capacity)))
    check(f"{capacity}% discharging is {want}", out.get("class"), want)
    check(f"{capacity}% discharging shows its percentage", out.get("text"), f" {capacity}%")
check("100% keeps all three digits", status(supply(bat(100, "Full"))).get("text"), " 100%")
for state in ("Charging", "Full", "Not charging"):
    out = status(supply(bat(3, state)))
    if state != "Not charging":
        check(f"3% {state} is normal", out.get("class"), "normal")
    check(f"3% {state} still shows the percentage", out.get("text"), " 3%")
out = status(supply(bat(3, scope="Device")))
check("a scope=Device battery alone is ignored", (out.get("class"), out.get("tooltip")), ("normal", "Control center"))
check("a scope=Device battery alone gives no text", out.get("text"), "")
out = status(supply(bat(3, scope="Device"), bat(15)))
check("a scope=Device battery does not shadow the system one", out.get("class"), "low")
check("the text is the system battery, not the scope=Device one", out.get("text"), " 15%")
check("mains and unreadable capacity are skipped", status(supply({"type": "Mains", "capacity": 1}, bat("n/a"), bat(4))).get("class"), "critical")
out = status(supply())
check("no power supply at all is normal", out.get("class"), "normal")
check("no battery gives an empty text, not even a space", out.get("text"), "")
for label, devices in (("mains only", [{"type": "Mains", "online": 1}]), ("unreadable capacity only", [bat("n/a")])):
    check(f"{label} gives an empty text", status(supply(*devices)).get("text"), "")

print("status with a fake airplane bin")
for mode, state, tip in (("airplane", "airplane", "Control center · Airplane mode"),
                         ("wifi-off", "airplane", "Control center · Wi-Fi off"),
                         ("online", "normal", "Control center")):
    fake = mode_bin(mode)
    out = status(supply(), fake)
    check(f"airplane alt {mode} gives {state}", (out.get("class"), out.get("tooltip")), (state, tip))
    check(f"airplane alt {mode} without a battery gives an empty text", out.get("text"), "")
    check(f"airplane alt {mode}: the bin is only asked for status", Path(f"{fake}.calls").read_text(), "status\n")
check("broken airplane output is normal", status(supply(), fake_airplane("echo nonsense")).get("class"), "normal")
check("low battery wins over airplane", status(supply(bat(10)), mode_bin("airplane")).get("class"), "low")
out = status(supply(bat(90)), mode_bin("airplane"))
check("airplane mode shows on a healthy battery", out.get("class"), "airplane")
check("airplane mode keeps the percentage", out.get("text"), " 90%")

print("bar_state")
b = lambda capacity, charging=False: {"capacity": capacity, "charging": charging, "time": ""}
for args, want in (((None, ""), "normal"), ((None, "online"), "normal"), ((None, "wifi-off"), "airplane"),
                   ((b(20), ""), "low"), ((b(5), "airplane"), "critical"), ((b(2, True), ""), "normal"),
                   ((b(2, True), "airplane"), "airplane")):
    check(f"bar_state{args} is {want}", cc.bar_state(*args), want)

print("layout_label")
labels = {"format-en": "EN", "format-it": "IT", "format-ch": "CH"}
for name, want in (("English (US)", "EN"), ("us", "EN"), ("Italian", "IT"), ("it", "IT"),
                   ("ch(fr)", "CH"), ("German", "German"), ("", "")):
    check(f"layout_label({name!r}) is {want!r}", cc.layout_label(name, labels), want)

print("time_left")


def left(state, **files):
    return cc.time_left(supply(files) / "dev0", state)


check("energy and power", left("Discharging", energy_now=50000000, power_now=20000000), "2h 30m")
check("charge and current fallback", left("Discharging", charge_now=1100, current_now=1000), "1h 06m")
check("zero rate gives nothing", left("Discharging", energy_now=5, power_now=0), "")
check("no readings give nothing", left("Discharging"), "")
check("charging gives nothing", left("Charging", energy_now=50000000, power_now=20000000), "")

print("battery health")


def health(**files):
    return cc.health(supply(files) / "dev0")


check("energy readings", health(energy_full=45, energy_full_design=60), 75)
check("charge readings as fallback", health(charge_full=4000, charge_full_design=5000), 80)
check("energy wins over charge", health(energy_full=90, energy_full_design=100, charge_full=1, charge_full_design=2), 90)
check("zero energy design falls back to charge", health(energy_full=5, energy_full_design=0, charge_full=1, charge_full_design=2), 50)
check("rounded to the nearest percent", health(energy_full=2, energy_full_design=3), 67)
check("above design is capped at 100", health(energy_full=110, energy_full_design=100), 100)
check("no readings is None", health(), None)
check("full without design is None", health(energy_full=45), None)
check("mixed energy and charge files are None", health(energy_full=45, charge_full_design=60), None)
check("zero design is None", health(charge_full=45, charge_full_design=0), None)
check("unreadable values are None", health(energy_full="n/a", energy_full_design=60), None)


def read_battery(*devices):
    os.environ["CC_POWER_SUPPLY_DIR"] = str(supply(*devices))
    try:
        return cc.battery()
    finally:
        del os.environ["CC_POWER_SUPPLY_DIR"]


got = read_battery(bat(70, energy_full=45, energy_full_design=60))
check("battery() reports capacity and health", got and (got["capacity"], got["health"]), (70, 75))
got = read_battery(bat(70))
check("battery() reports health None when the kernel gives none", got and got.get("health", "missing"), None)
check("status is unchanged by health files", status(supply(bat(15, energy_full=1, energy_full_design=2))).get("tooltip"),
      "Control center · Battery 15%")

print("time_to_full, battery_tip, airplane_status")


def to_full(state, **files):
    return cc.time_to_full(supply(files) / "dev0", state)


check("to full from energy and power", to_full("Charging", energy_now=10000000, energy_full=60000000, power_now=20000000), "2h 30m")
check("to full from charge and current", to_full("Charging", charge_now=900, charge_full=2000, current_now=1000), "1h 06m")
check("already full is zero", to_full("Charging", energy_now=60, energy_full=60, power_now=10), "0h 00m")
check("now above full gives nothing", to_full("Charging", energy_now=61, energy_full=60, power_now=10), "")
check("zero charge rate gives nothing", to_full("Charging", energy_now=1, energy_full=60, power_now=0), "")
check("no full reading gives nothing", to_full("Charging", energy_now=1, power_now=10), "")
for state in ("Discharging", "Full", "Not charging"):
    check(f"{state} has no time to full", to_full(state, energy_now=1, energy_full=60, power_now=10), "")

got = read_battery(bat(20, "Charging", energy_now=10, energy_full=60, power_now=20))
check("battery() reports status and to_full while charging", got and (got["status"], got["to_full"], got["time"]), ("Charging", "2h 30m", ""))
got = read_battery(bat(70, energy_now=50, energy_full=60, power_now=20))
check("battery() reports no to_full while discharging", got and (got["status"], got["to_full"], got["time"]), ("Discharging", "", "2h 30m"))

tip = lambda time="", full="", state="Full": cc.battery_tip({"time": time, "to_full": full, "status": state})
check("tip: time left", tip(time="2h 30m", state="Discharging"), "2h 30m until empty")
check("tip: time to full", tip(full="1h 06m", state="Charging"), "1h 06m until full")
check("tip: neither falls back to the status", tip(), "Full")


def airplane(body):
    return cc.airplane_status({"airplane": None if body is None else str(fake_airplane(body))})


check("airplane_status returns mode and tooltip", airplane("echo '{\"alt\":\"wifi-off\",\"tooltip\":\"Wi-Fi is off\"}'"), ("wifi-off", "Wi-Fi is off"))
check("airplane_status without a tooltip", airplane("echo '{\"alt\":\"airplane\"}'"), ("airplane", ""))
check("airplane_status on broken output", airplane("echo nonsense"), ("", ""))
check("airplane_status without alt", airplane("echo '{\"tooltip\":\"x\"}'"), ("", ""))
check("airplane_status without the command", airplane(None), ("", ""))
check("airplane_mode is the mode alone",
      cc.airplane_mode({"airplane": str(fake_airplane("echo '{\"alt\":\"airplane\",\"tooltip\":\"t\"}'"))}), "airplane")

print("mic_tip, bluetooth_tip")
INSPECT = 'id 52, type PipeWire:Interface:Node\n  * node.description = "USB Mic"\n  * node.name = "alsa_input"\n'
check("no default source is No microphone", cc.mic_tip("", ""), "No microphone")
check("no volume reading wins over a device name", cc.mic_tip(INSPECT, ""), "No microphone")
check("live with volume %", cc.mic_tip(INSPECT, "Volume: 0.45"), "USB Mic\nLive · volume 45%")
check("muted keeps the volume", cc.mic_tip(INSPECT, "Volume: 0.40 [MUTED]"), "USB Mic\nMuted · volume 40%")
check("boosted volume above 100%", cc.mic_tip(INSPECT, "Volume: 1.50"), "USB Mic\nLive · volume 150%")
check("unnamed device shows the state alone", cc.mic_tip("", "Volume: 0.00"), "Live · volume 0%")
check("unparsable volume has no percentage", cc.mic_tip(INSPECT, "[MUTED]"), "USB Mic\nMuted")

DEVICES = "Device AA:BB:CC:00:00:01 Head Phones\nDevice AA:BB:CC:00:00:02 Mouse\n"
INFO = {"AA:BB:CC:00:00:01": "\tConnected: yes\n\tBattery Percentage: 0x50 (80)\n", "AA:BB:CC:00:00:02": "\tConnected: yes\n"}
asked = []


def info(address):
    asked.append(address)
    return INFO.get(address, "")


check("powered off is off, whatever is listed", cc.bluetooth_tip("\tPowered: no\n", DEVICES, info), "Bluetooth is off")
check("no controller output is off", cc.bluetooth_tip("", "", info), "Bluetooth is off")
check("off asks no device for its info", asked, [])
check("on with nothing connected", cc.bluetooth_tip("\tPowered: yes\n", "", info), "Bluetooth is on\nNothing connected")
check("devices with and without battery, in order", cc.bluetooth_tip("\tPowered: yes\n", DEVICES, info),
      "Bluetooth is on\nHead Phones · 80%\nMouse")
check("each connected device is asked by its address", asked, list(INFO))

print("outline geometry")
E, EPS = cc.SMOOTH_EXTENT, 1e-6


def outline_points(ops):
    return [p for _, *pts in ops for p in pts]


def inside(points, width, height, margin=0.0):
    return all(margin - EPS <= x <= width - margin + EPS and margin - EPS <= y <= height - margin + EPS for x, y in points)


def close(a, b, tol=1e-6):
    return abs(a[0] - b[0]) <= tol and abs(a[1] - b[1]) <= tol


for width, height, radius, effective in ((328, 88, 20, 20), (328, 40, 20, 40 / (2 * E)), (30, 200, 20, 30 / (2 * E)), (10, 10, 20, 10 / (2 * E))):
    ops = cc.smooth_outline(width, height, radius)
    tag = f"smooth_outline({width}, {height}, {radius})"
    check(f"{tag}: radius is {effective:.3f}", close(ops[0][1], (E * effective, 0.0)), True)
    check(f"{tag}: one move, then four times line and three cubics",
          [o[0] for o in ops], ["move"] + ["line", "cubic", "cubic", "cubic"] * 4)
    check(f"{tag}: closed", close(ops[-1][-1], ops[0][1]), True)
    points = outline_points(ops)
    check(f"{tag}: stays in bounds", inside(points, width, height), True)
    check(f"{tag}: reaches all four edges",
          [min(x for x, _ in points), min(y for _, y in points), max(x for x, _ in points), max(y for _, y in points)]
          == [0.0, 0.0, float(width), float(height)], True)
check("control: the bounds test rejects an outside point", inside([(11.0, 0.0)], 10, 10), False)


def dense(ops, shift, n=600):
    points, at = [], ops[0][1]
    for op, *pts in ops[1:]:
        if op == "cubic":
            curve = (at, *pts)
            for i in range(n + 1):
                t = i / n
                w = ((1 - t) ** 3, 3 * (1 - t) ** 2 * t, 3 * (1 - t) * t * t, t**3)
                points.append(tuple(shift + sum(w[j] * curve[j][k] for j in range(4)) for k in (0, 1)))
        at = pts[-1]
    return points


W, H, R, PAD, STEPS = 352, 300, cc.RADIUS, cc.PADDING, 24
tile = dense(cc.smooth_outline(W - 2 * PAD, H - 2 * PAD, R), PAD)
for inset in (0.0, 0.5):
    points = cc.parallel_outline(W, H, R, PAD, inset)
    tag = f"parallel_outline(inset={inset})"
    gaps = [min(((x - a) ** 2 + (y - b) ** 2) ** 0.5 for a, b in tile) for x, y in points]
    check(f"{tag}: {STEPS + 1} points per cubic", len(points), 12 * (STEPS + 1))
    check(f"{tag}: every point is pad - inset from the tile outline",
          [round(g, 2) for g in (min(gaps), max(gaps))], [PAD - inset] * 2)
    check(f"{tag}: stays inside the rectangle", inside(points, W, H, inset), True)
    check(f"{tag}: reaches all four edges",
          [round(v, 6) for v in (min(x for x, _ in points), min(y for _, y in points),
                                 max(x for x, _ in points), max(y for _, y in points))],
          [inset, inset, W - inset, H - inset])

print("test hooks (stubbed gi, no window)")


class Widget:
    def __init__(self, *args, **kwargs):
        pass

    def __getattr__(self, name):
        mock = MagicMock()
        setattr(self, name, mock)
        return mock


class App(Widget):
    instances = []

    def do_startup(self, *_args):
        pass

    def run(self, _argv):
        App.instances.append(self)


fake_gi = MagicMock()
repo = fake_gi.repository
repo.Gtk.Application, repo.Gtk.Box, repo.Gtk.Button = App, Widget, Widget
saved = {k: sys.modules.get(k) for k in ("gi", "gi.repository")}
sys.modules.update({"gi": fake_gi, "gi.repository": repo})
with patch("ctypes.CDLL"):
    cc.panel({"colors": {}, "top": 1, "right": 2}, "unused.css")
for k, v in saved.items():
    sys.modules.pop(k) if v is None else sys.modules.update({k: v})
check("control: the panel was built on the stub, not on GTK", len(App.instances), 1)


def hooks(**env):
    """What place() schedules and dump() does under the given hook variables."""
    app = App.instances[0]
    repo.GLib.reset_mock()
    app.host, app.windows, app.box, app.refresh = None, [MagicMock()], MagicMock(), lambda: True
    app.render = MagicMock()
    with patch.dict(os.environ, env):
        for name in ("CC_RENDER", "CC_GEOMETRY_DUMP"):
            if name not in env:
                os.environ.pop(name, None)
        try:
            app.place(None)
        except Exception as error:
            return "place raised", repr(error)
        dumps = [c.args for c in repo.GLib.timeout_add.call_args_list if c.args[1] == app.dump]
        try:
            for args in dumps:
                app.host = MagicMock()
                app.host.get_width.return_value = app.host.get_height.return_value = 100
                rect = MagicMock()
                for getter in ("get_x", "get_y", "get_width", "get_height"):
                    getattr(rect, getter).return_value = 1.0
                app.box.compute_bounds.return_value = (True, rect)
                app.box.get_first_child.return_value = None
                args[1](*args[2:])
        except Exception as error:
            return "dump raised", repr(error)
    return [a[2] for a in dumps], [c.args for c in app.render.call_args_list]


dump_file, png = work / "geometry.json", str(work / "panel.png")
check("unset: nothing scheduled, nothing rendered", hooks(), ([], []))
check("CC_RENDER alone is inert", hooks(CC_RENDER=png), ([], []))
check("empty variables are inert", hooks(CC_RENDER="", CC_GEOMETRY_DUMP=""), ([], []))
check("control: inert runs wrote no dump", dump_file.exists(), False)
check("CC_GEOMETRY_DUMP alone dumps and does not render", hooks(CC_GEOMETRY_DUMP=str(dump_file)), ([str(dump_file)], []))
check("the dump holds the panel rectangle", "panel" in json.loads(dump_file.read_text())["rects"] if dump_file.exists() else None, True)
check("both variables dump and render", hooks(CC_GEOMETRY_DUMP=str(dump_file), CC_RENDER=png), ([str(dump_file)], [(png,)]))
dump_file.unlink(missing_ok=True)
with patch.dict(os.environ, {"CC_GEOMETRY_DUMP": str(dump_file), "CC_RENDER": png}):
    status(supply(bat(80)))
check("status ignores both variables", (dump_file.exists(), Path(png).exists()), (False, False))

print("panel behaviour (stubbed gi, no process is started)")


def open_panel(**cfg):
    """A fresh panel object on the stub and the commands opening it spawned."""
    with patch.dict(sys.modules, {"gi": fake_gi, "gi.repository": repo}), patch("ctypes.CDLL"):
        cc.panel({"colors": {}, "top": 1, "right": 2, **cfg}, "unused.css")
    app = App.instances[-1]
    app.build, app.dismiss = MagicMock(), MagicMock()
    repo.Gdk.Display.get_default.return_value.get_monitors.return_value.get_n_items.return_value = 0
    with patch("subprocess.Popen") as popen:
        app.do_activate()
    del app.build
    return app, [c.args[0] for c in popen.call_args_list]


check("opening spawns nothing, closing other panels is waybar-panel's job", open_panel(closeNotifications="close-cmd")[1], [])


def read_mic(volume):
    app, _ = open_panel()
    with patch.object(cc, "output", lambda cmd: volume if "get-volume" in cmd else ""):
        return app.read_mic()[0]


for label, volume, live in (("unmuted source is live", "Volume: 0.45", True),
                            ("muted source is not", "Volume: 0.45 [MUTED]", False),
                            ("no source is not", "", False)):
    check(f"read_mic: {label}", read_mic(volume), live)
app, _ = open_panel()
app.windows = [MagicMock()]
with patch("subprocess.Popen") as popen:
    app.do_activate()
check("a second toggle closes without spawning", (app.dismiss.call_count, popen.call_count), (1, 0))


def built(**cfg):
    repo.Gtk.GestureClick.side_effect = lambda **kw: MagicMock(kw=kw)
    app, _ = open_panel(**cfg)
    buttons, actions = {}, {}

    def control(_parent, name, _title, action):
        buttons[name], actions[name] = MagicMock(), action
        app.tiles[name] = (MagicMock(), MagicMock())
        return buttons[name]

    def power(_parent, name, _glyph, _color, _title, action):
        actions[name] = action
        app.tiles[name] = (MagicMock(), MagicMock())

    app.control_tile, app.power_button = control, power
    app.info_tile, app.battery_tile, app.find, app.dismiss = MagicMock(), MagicMock(), MagicMock(), MagicMock()
    with patch.dict(os.environ, {"CC_POWER_SUPPLY_DIR": str(supply())}):
        app.build()
    return app, buttons, actions


def spawned(action):
    with patch("subprocess.Popen") as popen:
        action()
    return [c.args[0] for c in popen.call_args_list]


app, buttons, actions = built(bluetoothToggle="toggle-cmd", bluetoothOpen="open-cmd")
added = buttons["bluetooth"].add_controller.call_args_list
check("bluetooth tile has one extra click gesture", len(added), 1)
if added:
    gesture = added[0].args[0]
    check("the gesture is on the secondary button", gesture.kw, {"button": repo.Gdk.BUTTON_SECONDARY})
    handler = gesture.connect.call_args.args[1]
    check("right click runs bluetoothToggle", spawned(lambda: handler(gesture, 1, 0, 0)), ["toggle-cmd"])
    check("right click keeps the panel open", app.dismiss.call_count, 0)
check("left click opens the manager", (spawned(actions["bluetooth"]), app.dismiss.call_count), (["open-cmd"], 1))
_, buttons, _ = built(bluetoothToggle=None, bluetoothOpen=None)
check("bluetoothToggle null adds no gesture", buttons["bluetooth"].add_controller.call_count, 0)

_, buttons, _ = built(airplane="airplane-bin", airplaneMenu="menu-cmd")
added = buttons["airplane"].add_controller.call_args_list
check("airplane tile has one extra click gesture", len(added), 1)
if added:
    gesture = added[0].args[0]
    app = App.instances[-1]
    handler = gesture.connect.call_args.args[1]
    check("right click on airplane runs airplaneMenu as given and closes the panel",
          (gesture.kw, spawned(lambda: handler(gesture, 1, 0, 0)), app.dismiss.call_count),
          ({"button": repo.Gdk.BUTTON_SECONDARY}, ["menu-cmd"], 1))

print("close action and surfaces (stubbed gi)")


def started():
    repo.Gio.reset_mock()
    app, _ = open_panel()
    with patch.dict(sys.modules, {"gi": fake_gi, "gi.repository": repo}):
        app.do_startup()
    return app


app = started()
action = repo.Gio.SimpleAction.new.return_value
check("a close action is registered on the application",
      (repo.Gio.SimpleAction.new.call_args.args, [c.args for c in app.add_action.call_args_list]),
      (("close", None), [(action,)]))
signal_name, on_close = action.connect.call_args.args
app.dismiss.reset_mock()
on_close(action, None)
check("activating close dismisses the panel", (signal_name, app.dismiss.call_count), ("activate", 1))
del app.dismiss
repo.Gtk4LayerShell.reset_mock()
repo.Gdk.Display.get_default.return_value.get_monitors.return_value.get_n_items.return_value = 2
app.build = MagicMock()
app.do_activate()
check("every click catcher uses exclusive zone 0, so the bar stays clickable",
      [c.args[1] for c in repo.Gtk4LayerShell.set_exclusive_zone.call_args_list], [0, 0])

POWER = {"suspend": "suspend-cmd", "reboot": "reboot-cmd", "poweroff": "poweroff-cmd"}
for name, cmd in POWER.items():
    app, _, actions = built(**POWER)
    check(f"{name}: first click only arms", (spawned(actions[name]), app.dismiss.call_count), ([], 0))
    check(f"{name}: second click runs it and closes", (spawned(actions[name]), app.dismiss.call_count), ([cmd], 1))
app, _, actions = built(**POWER)
spawned(actions["suspend"])
check("arming another power button does not run suspend", spawned(actions["reboot"]), [])
app, _, actions = built(**POWER)
spawned(actions["suspend"])
app.expire()
check("an expired suspend confirmation needs two clicks again", spawned(actions["suspend"]), [])


def hover(powered, **cfg):
    app, _ = open_panel(**cfg)
    app.find, app.show_tile = MagicMock(), MagicMock()
    app.show_bluetooth((f"\tPowered: {powered}\n", "base"))
    return app.find.return_value.set_tooltip_text.call_args.args[0]


BOTH = {"bluetoothOpen": "o", "bluetoothToggle": "t"}
OPEN = "Click to open the manager"
check("tooltip hints while on", hover("yes", **BOTH), f"base\n{OPEN}\nRight click to turn it off")
check("tooltip hints while off", hover("no", **BOTH), f"base\n{OPEN}\nRight click to turn it on")
check("no hints without commands", hover("yes", bluetoothOpen=None, bluetoothToggle=None), "base")
check("open hint only", hover("yes", bluetoothOpen="o"), f"base\n{OPEN}")


def tile_tip(tile, method, value):
    app, _ = open_panel(layouts={})
    app.tiles = {tile: (MagicMock(), MagicMock())}
    app.find = MagicMock()
    getattr(app, method)(value)
    return app.find.return_value.set_tooltip_text.call_args.args[0]


for tile, method, value, hint in (("keyboard", "show_keyboard", "English (US)", "Click to change the layout"),
                                  ("weather", "show_weather", "☀ +5°C", "Click to open wttr.in in the browser")):
    check(f"{tile} tooltip: value, then the click hint", tile_tip(tile, method, value), f"{value}\n{hint}")
    check(f"{tile} tooltip: the hint alone for an empty value", tile_tip(tile, method, ""), hint)

print(f"\n{'FAILED ' + str(len(failures)) + ' of ' + str(total) if failures else 'All ' + str(total) + ' checks passed.'}")
sys.exit(1 if failures else 0)
