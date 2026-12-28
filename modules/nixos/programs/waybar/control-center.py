"""Waybar control center: `status` feeds the bar icon, `toggle` opens or closes the panel.

The first `toggle` stays resident; the bar then only activates it over D-Bus (same effect, no startup cost).

See Documentation/features.md. Test hooks: CC_POWER_SUPPLY_DIR (fake sysfs),
CC_GEOMETRY_DUMP (write the laid-out widget rectangles as JSON), CC_RENDER (with it, also save
the panel alone as a PNG, so checking the design never captures the screen).
"""

import argparse
import json
import os
import re
import shlex
import subprocess
import sys
import threading
from pathlib import Path

APP_ID = "dev.krit.WaybarControlCenter"
LOW, CRITICAL = 20, 5
CONFIRM_SECONDS = 3
# One radius for the panel and every tile. A smoothed corner runs SMOOTH_EXTENT * RADIUS along each edge,
# so tiles under 61px (the battery row) get a slightly smaller one.
RADIUS = 20
SMOOTH_EXTENT = 1.528665
# Apple-style continuous corner, as (distance from the side edge, distance from the top edge) in radii.
CORNER = (
    ((1.088493, 0.0), (0.868407, 0.0), (0.631494, 0.074911)),
    ((0.372824, 0.169060), (0.169060, 0.372824), (0.074911, 0.631494)),
    ((0.0, 0.868407), (0.0, 1.088493), (0.0, SMOOTH_EXTENT)),
)

# Sizes in logical px. Tiles of a row plus their gaps always add up to CONTENT.
PADDING, GAP, SECTION_GAP = 12, 8, 16
CONTENT = 328
# The two status tiles are narrower than half a row: the pair keeps the outer edges, the gap takes the rest.
INFO_WIDTH = 128
PANEL_WIDTH = CONTENT + 2 * PADDING
HEADING_HEIGHT, INFO_HEIGHT, BATTERY_HEIGHT, CONTROL_HEIGHT, POWER_HEIGHT = 24, 64, 40, 88, 68

LAYOUT_NAMES = {"en": ("english", "us"), "it": ("italian", "it"), "de": ("german", "de"), "fr": ("french", "fr")}


def smooth_outline(width, height, radius):
    """Outline of a rectangle with continuous corners: ("move"|"line", point) and ("cubic", c1, c2, end)."""
    r = min(radius, width / (2 * SMOOTH_EXTENT), height / (2 * SMOOTH_EXTENT))
    e = SMOOTH_EXTENT * r
    # Each corner as a map from (along the incoming side, along the outgoing one), going clockwise.
    corners = (
        lambda x, y: (width - x * r, y * r),
        lambda x, y: (width - y * r, height - x * r),
        lambda x, y: (x * r, height - y * r),
        lambda x, y: (y * r, x * r),
    )
    ops = [("move", (e, 0.0))]
    for at in corners:
        ops.append(("line", at(SMOOTH_EXTENT, 0.0)))
        ops.extend(("cubic", at(*c1), at(*c2), at(*end)) for c1, c2, end in CORNER)
    return ops


def parallel_outline(width, height, radius, pad, inset=0.0, steps=24):
    """Points of the outline running `pad - inset` outside the smooth corners of a tile that sits `pad`
    inside a width x height rectangle: curve and tile curve start level and keep one gap all the way."""
    ops = smooth_outline(width - 2 * pad, height - 2 * pad, radius)
    points, at = [], ops[0][1]
    for op, *pts in ops[1:]:
        if op == "cubic":
            curve = (at, *pts)
            for i in range(steps + 1):
                t, u = i / steps, 1 - i / steps
                x, y = (u**3 * curve[0][k] + 3 * u * u * t * curve[1][k] + 3 * u * t * t * curve[2][k]
                        + t**3 * curve[3][k] for k in (0, 1))
                dx, dy = (3 * u * u * (curve[1][k] - curve[0][k]) + 6 * u * t * (curve[2][k] - curve[1][k])
                          + 3 * t * t * (curve[3][k] - curve[2][k]) for k in (0, 1))
                length = (dx * dx + dy * dy) ** 0.5
                # Clockwise with y down, so (dy, -dx) points outwards.
                out = pad - inset
                points.append((pad + x + out * dy / length, pad + y - out * dx / length))
        at = pts[-1]
    return points


def read(path):
    try:
        return Path(path).read_text().strip()
    except OSError:
        return ""


def battery():
    """The system battery, or None. Mice and gamepads report scope=Device and are skipped."""
    root = Path(os.environ.get("CC_POWER_SUPPLY_DIR", "/sys/class/power_supply"))
    for dev in sorted(root.glob("*")):
        if read(dev / "type") != "Battery" or read(dev / "scope") == "Device":
            continue
        capacity = read(dev / "capacity")
        if not capacity.isdigit():
            continue
        status = read(dev / "status")
        return {"capacity": int(capacity), "charging": status in ("Charging", "Full"), "time": time_left(dev, status),
                "health": health(dev), "status": status, "to_full": time_to_full(dev, status)}
    return None


def health(dev):
    """Full charge as a percentage of the design capacity, or None when the kernel reports neither."""
    for full, design in (("energy_full", "energy_full_design"), ("charge_full", "charge_full_design")):
        a, b = read(dev / full), read(dev / design)
        if a.isdigit() and b.isdigit() and int(b) > 0:
            return min(round(int(a) * 100 / int(b)), 100)
    return None


def time_left(dev, status):
    if status != "Discharging":
        return ""
    for now, rate in (("energy_now", "power_now"), ("charge_now", "current_now")):
        a, b = read(dev / now), read(dev / rate)
        if a.isdigit() and b.isdigit() and int(b) > 0:
            minutes = int(a) * 60 // int(b)
            return f"{minutes // 60}h {minutes % 60:02d}m"
    return ""


def time_to_full(dev, status):
    if status != "Charging":
        return ""
    for kind, rate in (("energy", "power_now"), ("charge", "current_now")):
        a, b, c = read(dev / f"{kind}_now"), read(dev / f"{kind}_full"), read(dev / rate)
        if a.isdigit() and b.isdigit() and c.isdigit() and int(c) > 0 and int(b) >= int(a):
            minutes = (int(b) - int(a)) * 60 // int(c)
            return f"{minutes // 60}h {minutes % 60:02d}m"
    return ""


def battery_tip(bat):
    """What hovering the old battery module told: the status and how long it lasts."""
    if bat["time"]:
        return f"{bat['time']} until empty"
    if bat["to_full"]:
        return f"{bat['to_full']} until full"
    return bat["status"]


def mic_tip(inspect, volume):
    """Device name and level of the default source, from `wpctl inspect` and `wpctl get-volume`."""
    if not volume:
        return "No microphone"
    name = re.search(r'node\.description = "(.*)"', inspect)
    level = re.search(r"Volume: ([0-9.]+)", volume)
    state = "Muted" if "MUTED" in volume else "Live"
    if level:
        state += f" · volume {round(float(level[1]) * 100)}%"
    return f"{name[1]}\n{state}" if name else state


def bluetooth_tip(show, devices, info):
    """On or off, then the connected devices with their battery. `info` maps an address to
    `bluetoothctl info` output."""
    if "Powered: yes" not in show:
        return "Bluetooth is off"
    lines = []
    for address, name in re.findall(r"^Device (\S+) (.+)$", devices, re.MULTILINE):
        level = re.search(r"Battery Percentage:.*\((\d+)\)", info(address))
        lines.append(f"{name} · {level[1]}%" if level else name)
    return "\n".join(["Bluetooth is on", *(lines or ["Nothing connected"])])


def bar_state(bat, airplane_mode):
    if bat and not bat["charging"]:
        if bat["capacity"] <= CRITICAL:
            return "critical"
        if bat["capacity"] <= LOW:
            return "low"
    if airplane_mode not in ("", "online"):
        return "airplane"
    return "normal"


def layout_label(name, labels):
    """Map a compositor layout name ("English (US)") to the host's waybarLayout label."""
    low = name.lower()
    for key, text in labels.items():
        code = key.removeprefix("format-")
        if any(low.startswith(prefix) for prefix in LAYOUT_NAMES.get(code, (code,))):
            return text
    return name


def output(cmd, timeout=5):
    try:
        return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=timeout).stdout.strip()
    except subprocess.TimeoutExpired:
        return ""


def airplane_status(cfg):
    """(mode, tooltip) as `airplane status` reports them, both empty without the command."""
    if not cfg.get("airplane"):
        return "", ""
    try:
        data = json.loads(output(f"{cfg['airplane']} status"))
        return data["alt"], data.get("tooltip", "")
    except (ValueError, KeyError):
        return "", ""


def airplane_mode(cfg):
    return airplane_status(cfg)[0]


def status(cfg):
    bat = battery()
    mode = airplane_mode(cfg)
    state = bar_state(bat, mode)
    tip = ["Control center"]
    if bat:
        tip.append(f"Battery {bat['capacity']}%")
    if mode not in ("", "online"):
        tip.append("Airplane mode" if mode == "airplane" else "Wi-Fi off")
    # Shown next to the icon. Empty without a battery, so the pill keeps only the centred icon.
    text = f" {bat['capacity']}%" if bat else ""
    print(json.dumps({"text": text, "alt": state, "class": state, "tooltip": " · ".join(tip)}))


def panel(cfg, css_path):
    # libgtk4-layer-shell has to be loaded before libwayland-client, so before gi.
    from ctypes import CDLL

    CDLL(os.environ.get("CC_LAYER_SHELL", "libgtk4-layer-shell.so"))
    import gi

    # GTK's desktop portal handshake delays opening by about a second and the panel needs none of it.
    os.environ["GDK_DEBUG"] = "no-portals"
    gi.require_version("Gtk", "4.0")
    gi.require_version("Gdk", "4.0")
    gi.require_version("Gtk4LayerShell", "1.0")
    gi.require_version("Gsk", "4.0")
    gi.require_version("Graphene", "1.0")
    from gi.repository import Gdk, GLib, Graphene, Gsk, Gtk, Pango
    from gi.repository import Gtk4LayerShell as Shell

    del os.environ["GDK_DEBUG"]  # the apps started from the panel keep their portals

    colors = cfg["colors"]

    def label(text="", cls="value", xalign=0.0):
        w = Gtk.Label(label=text, xalign=xalign)
        w.add_css_class(cls)
        # A long value is cut off, it never widens its tile.
        w.set_ellipsize(Pango.EllipsizeMode.END)
        w.set_max_width_chars(1)
        w.set_hexpand(True)
        return w

    def icon(glyph="", color=None):
        w = Gtk.Label()
        w.add_css_class("icon")
        set_icon(w, glyph, color)
        return w

    def set_icon(w, glyph, color):
        w.set_markup(f"<span color='{colors[color]}'>{glyph}</span>" if color else glyph)

    def rgba(name, alpha=1.0):
        c = Gdk.RGBA()
        c.parse(colors[name])
        c.alpha = alpha
        return c

    def paint(widget, snapshot, fill, line, line_width=1.0, shadow=False, around=0):
        """GTK CSS only draws circular corners, so the surfaces are painted here."""
        ok, box = widget.compute_bounds(widget)
        if not ok:
            return

        def path(inset):
            builder = Gsk.PathBuilder()
            if around:
                points = parallel_outline(box.get_width(), box.get_height(), RADIUS, around, inset)
                for i, (x, y) in enumerate(points):
                    (builder.line_to if i else builder.move_to)(box.get_x() + x, box.get_y() + y)
                builder.close()
                return builder.to_path()
            for op, *pts in smooth_outline(box.get_width() - 2 * inset, box.get_height() - 2 * inset, RADIUS - inset):
                xy = [v for x, y in pts for v in (box.get_x() + inset + x, box.get_y() + inset + y)]
                {"move": builder.move_to, "line": builder.line_to, "cubic": builder.cubic_to}[op](*xy)
            builder.close()
            return builder.to_path()

        if shadow:
            snapshot.save()
            snapshot.translate(Graphene.Point().init(0, 4))
            snapshot.push_blur(12)
            snapshot.append_fill(path(0), Gsk.FillRule.WINDING, rgba("panel", 0.45))
            snapshot.pop()
            snapshot.restore()
        snapshot.append_fill(path(0), Gsk.FillRule.WINDING, fill)
        snapshot.append_stroke(path(line_width / 2), Gsk.Stroke(line_width), line)

    def paint_tile(tile, snapshot):
        flags = tile.get_state_flags()
        fill = rgba("alarm" if tile.has_css_class("confirm") else "tile")
        if flags & Gtk.StateFlags.FOCUS_VISIBLE:
            paint(tile, snapshot, fill, rgba("ring"), 2.0)
        else:
            hover = isinstance(tile, Gtk.Button) and flags & Gtk.StateFlags.PRELIGHT
            paint(tile, snapshot, fill, rgba("line", 0.5 if hover else 0.16))

    class Surface(Gtk.Box):
        def do_snapshot(self, snapshot):
            paint(self, snapshot, rgba("panel"), rgba("line", 0.16), shadow=True, around=PADDING)
            Gtk.Box.do_snapshot(self, snapshot)

    class Card(Gtk.Box):
        def do_snapshot(self, snapshot):
            paint_tile(self, snapshot)
            Gtk.Box.do_snapshot(self, snapshot)

    class Tile(Gtk.Button):
        def __init__(self, **kwargs):
            super().__init__(**kwargs)
            self.connect("state-flags-changed", lambda *_: self.queue_draw())

        def do_snapshot(self, snapshot):
            paint_tile(self, snapshot)
            Gtk.Button.do_snapshot(self, snapshot)

    def spawn(cmd):
        subprocess.Popen(cmd, shell=True, start_new_session=True,
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    class Panel(Gtk.Application):
        def __init__(self):
            super().__init__(application_id=APP_ID)
            self.windows = []
            self.host = None
            self.had_focus = False
            self.armed = None
            self.tiles = {}
            self.timer = self.pending = 0

        def do_startup(self):
            Gtk.Application.do_startup(self)
            # Stay running with no window, so the next click opens at once.
            self.hold()
            provider = Gtk.CssProvider()
            provider.load_from_path(css_path)
            # Above the user's gtk.css, so the desktop theme cannot resize the tiles.
            Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), provider,
                                                      Gtk.STYLE_PROVIDER_PRIORITY_USER + 100)

        def do_activate(self):
            # A second activation closes the panel.
            if self.windows:
                self.dismiss()
                return
            self.host, self.had_focus, self.tiles = None, False, {}
            display = Gdk.Display.get_default()
            # Only one of the two panels at a time.
            if cfg.get("closeNotifications"):
                spawn(cfg["closeNotifications"])
            self.box = self.build()
            monitors = display.get_monitors()
            # One transparent click catcher per monitor. The panel goes to the one under the pointer.
            for i in range(monitors.get_n_items()):
                self.windows.append(self.catcher(monitors.get_item(i)))
            for window in self.windows:
                window.present()
            if monitors.get_n_items() == 1:
                self.place(self.windows[0])
            else:
                # Wait for the pointer to say which monitor it is on.
                self.pending = GLib.timeout_add(150, self.place, None)

        def dismiss(self):
            self.disarm()
            for source in (self.timer, self.pending):
                if source:
                    GLib.source_remove(source)
            self.timer = self.pending = 0
            windows, self.windows = self.windows, []
            for window in windows:
                window.destroy()

        def catcher(self, monitor):
            window = Gtk.ApplicationWindow(application=self)
            window.add_css_class("catcher")
            Shell.init_for_window(window)
            Shell.set_namespace(window, "waybar-control-center")
            Shell.set_monitor(window, monitor)
            Shell.set_layer(window, Shell.Layer.TOP)
            for edge in (Shell.Edge.TOP, Shell.Edge.BOTTOM, Shell.Edge.LEFT, Shell.Edge.RIGHT):
                Shell.set_anchor(window, edge, True)
            # -1: cover the bar too, so the margins below are measured from the screen edge.
            Shell.set_exclusive_zone(window, -1)
            window.set_child(Gtk.Overlay(child=Gtk.Box()))

            motion = Gtk.EventControllerMotion()
            motion.connect("enter", lambda *_: self.place(window))
            window.add_controller(motion)

            click = Gtk.GestureClick(button=0)
            click.connect("pressed", self.outside, window)
            window.add_controller(click)

            keys = Gtk.EventControllerKey()
            keys.connect("key-pressed", self.key)
            window.add_controller(keys)

            window.connect("notify::is-active", self.focus_changed)
            return window

        def place(self, window):
            if window is None:
                self.pending = 0
            if self.host is None and self.windows:
                self.host = window or self.windows[0]
                self.box.set_halign(Gtk.Align.END)
                self.box.set_valign(Gtk.Align.START)
                self.box.set_margin_top(cfg["top"])
                self.box.set_margin_end(cfg["right"])
                self.host.get_child().add_overlay(self.box)
                Shell.set_keyboard_mode(self.host, Shell.KeyboardMode.EXCLUSIVE)
                self.refresh()
                self.timer = GLib.timeout_add_seconds(1, self.refresh)
                if os.environ.get("CC_GEOMETRY_DUMP"):
                    GLib.timeout_add(1500, self.dump, os.environ["CC_GEOMETRY_DUMP"])
            return GLib.SOURCE_REMOVE

        def outside(self, gesture, _n, x, y, window):
            target = window.pick(x, y, Gtk.PickFlags.DEFAULT)
            if target is None or not (target is self.box or target.is_ancestor(self.box)):
                self.dismiss()

        def key(self, _controller, keyval, _code, _state):
            if keyval == Gdk.KEY_Escape:
                self.dismiss()
                return True
            return False

        def focus_changed(self, *_):
            GLib.timeout_add(100, self.check_focus)

        def check_focus(self):
            # Another surface (Vicinae, a launcher) took the keyboard: get out of its way.
            active = any(w.is_active() for w in self.windows)
            if active:
                self.had_focus = True
            elif self.had_focus:
                self.dismiss()
            return GLib.SOURCE_REMOVE

        def build(self):
            box = Surface(orientation=Gtk.Orientation.VERTICAL)
            box.add_css_class("panel")
            box.set_size_request(PANEL_WIDTH, -1)

            def heading(text, first=False):
                w = label(text, "heading")
                w.set_size_request(-1, HEADING_HEIGHT)
                w.set_margin_top(0 if first else SECTION_GAP)
                box.append(w)

            def row():
                r = Gtk.Box(spacing=GAP, homogeneous=True)
                box.append(r)
                return r

            heading("Status", first=True)
            info = Gtk.Box()
            box.append(info)
            self.info_tile(info, "keyboard", "\U000f030c", "base0E", "Keyboard", self.next_layout)
            self.info_tile(info, "weather", "\U000f0595", "base0A", "Weather", self.open_weather)
            if battery():
                self.battery_tile(box)

            heading("Controls")
            controls = row()
            if cfg.get("airplane"):
                button = self.control_tile(controls, "airplane", "Airplane", lambda: self.confirm("airplane", self.toggle_airplane))
                right = Gtk.GestureClick(button=Gdk.BUTTON_SECONDARY)
                right.connect("pressed", lambda *_: self.leave(f"{cfg['airplane']} pick"))
                button.add_controller(right)
            button = self.control_tile(controls, "bluetooth", "Bluetooth",
                                       lambda: cfg.get("bluetoothOpen") and self.leave(cfg["bluetoothOpen"]))
            if cfg.get("bluetoothToggle"):
                right = Gtk.GestureClick(button=Gdk.BUTTON_SECONDARY)
                right.connect("pressed", lambda *_: spawn(cfg["bluetoothToggle"]))
                button.add_controller(right)
            self.control_tile(controls, "mic", "Microphone", self.toggle_mic)

            heading("Power")
            power = row()
            self.power_button(power, "suspend", "\U000f04b2", "base0D", "Suspend",
                              lambda: self.confirm("suspend", lambda: self.leave(cfg["suspend"])))
            self.power_button(power, "reboot", "\U000f0709", "base09", "Reboot",
                              lambda: self.confirm("reboot", lambda: self.leave(cfg["reboot"])))
            self.power_button(power, "poweroff", "\U000f0425", "base08", "Shut down",
                              lambda: self.confirm("poweroff", lambda: self.leave(cfg["poweroff"])))
            return box

        def button(self, parent, name, child, width, height, action):
            b = Tile(child=child, name=name)
            b.add_css_class("tile")
            b.set_size_request(width, height)
            b.connect("clicked", lambda *_: action())
            parent.append(b)
            return b

        def info_tile(self, parent, name, glyph, color, title, action):
            content = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, valign=Gtk.Align.CENTER, spacing=2)
            # Text ink sits low in its line box: this centres what the eye sees.
            content.set_margin_bottom(3)
            # Icon and title are one centred line, the value is centred under it.
            line = Gtk.Box(spacing=GAP, halign=Gtk.Align.CENTER)
            text = Gtk.Label(label=title)
            text.add_css_class("title")
            line.append(icon(glyph, color))
            line.append(text)
            value = label("…", "value", xalign=0.5)
            content.append(line)
            content.append(value)
            b = self.button(parent, name, content, INFO_WIDTH, INFO_HEIGHT, action)
            # Explicit on both: a child label's hexpand would otherwise widen the tile.
            b.set_hexpand(name == "weather")
            if name == "weather":
                b.set_halign(Gtk.Align.END)
            self.tiles[name] = (None, value)

        def battery_tile(self, parent):
            def text(value="", cls="value"):
                w = Gtk.Label(label=value)
                w.add_css_class(cls)
                return w

            # Name on the left, charge on the right, health with equal gaps between the two.
            content = Gtk.Box(hexpand=True)
            left = Gtk.Box(spacing=GAP + 2)
            glyph, value = icon(), text()
            left.append(glyph)
            left.append(text("Battery", "title"))
            content.append(left)
            self.health = text()
            self.health.set_hexpand(True)
            self.health.set_halign(Gtk.Align.CENTER)
            content.append(self.health)
            content.append(value)
            tile = Card(name="battery")
            tile.add_css_class("tile")
            tile.set_size_request(CONTENT, BATTERY_HEIGHT)
            tile.set_margin_top(GAP)
            tile.append(content)
            parent.append(tile)
            self.tiles["battery"] = (glyph, value)

        def control_tile(self, parent, name, title, action):
            content = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, valign=Gtk.Align.CENTER, spacing=2)
            glyph = icon()
            glyph.add_css_class("big")
            value = label("…", "value", xalign=0.5)
            content.append(glyph)
            content.append(label(title, "title", xalign=0.5))
            content.append(value)
            count = 3 if cfg.get("airplane") else 2
            b = self.button(parent, name, content, (CONTENT - GAP * (count - 1)) // count, CONTROL_HEIGHT, action)
            self.tiles[name] = (glyph, value)
            return b

        def power_button(self, parent, name, glyph, color, title, action):
            # Same icon size and spacing as the controls, so icon to label reads the same.
            content = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, valign=Gtk.Align.CENTER, spacing=0)
            content.set_margin_bottom(2)
            text = label(title, "title", xalign=0.5)
            mark = icon(glyph, color)
            mark.add_css_class("big")
            content.append(mark)
            content.append(text)
            self.button(parent, name, content, (CONTENT - GAP * 2) // 3, POWER_HEIGHT, action)
            self.tiles[name] = (mark, text)

        def confirm(self, name, action):
            """First click arms the button, a second one within CONFIRM_SECONDS runs it."""
            if self.armed and self.armed[0] == name:
                self.disarm()
                action()
                return
            self.disarm()
            glyph, value = self.tiles[name]
            saved = (value.get_label(), glyph.get_label())
            self.armed = (name, saved, GLib.timeout_add_seconds(CONFIRM_SECONDS, self.expire))
            value.set_label("Confirm?")
            # Drop the accent: the glyph takes the text colour computed for the alarm fill.
            glyph.set_text(glyph.get_text())
            self.find(name).add_css_class("confirm")

        def disarm(self):
            if self.armed:
                GLib.source_remove(self.armed[2])
                self.expire()

        def expire(self):
            name, (text, markup), _ = self.armed
            self.armed = None
            glyph, value = self.tiles[name]
            value.set_label(text)
            glyph.set_markup(markup)
            self.find(name).remove_css_class("confirm")
            return GLib.SOURCE_REMOVE

        def find(self, name):
            widget = self.tiles[name][1]
            while widget.get_name() != name:
                widget = widget.get_parent()
            return widget

        def leave(self, cmd):
            spawn(cmd)
            self.dismiss()

        def next_layout(self):
            spawn(cfg["keyboardNext"])
            GLib.timeout_add(150, lambda: self.refresh() and False)

        def open_weather(self):
            self.leave(cfg["weatherOpen"])

        def toggle_mic(self):
            spawn(cfg["micToggle"])
            GLib.timeout_add(150, lambda: self.refresh() and False)

        def toggle_airplane(self):
            spawn(f"{cfg['airplane']} toggle")

        def later(self, work, show):
            threading.Thread(target=lambda: GLib.idle_add(show, work()), daemon=True).start()

        def refresh(self):
            self.later(lambda: output(cfg["keyboardState"]), self.show_keyboard)
            if self.tiles["weather"][1].get_label() in ("…", "Unavailable"):
                self.later(lambda: output(cfg["weather"], timeout=12),
                           self.show_weather)
            self.later(self.read_mic, self.show_mic)
            self.later(self.read_bluetooth, self.show_bluetooth)
            if "airplane" in self.tiles:
                self.later(lambda: airplane_status(cfg), self.show_airplane)
            if "battery" in self.tiles:
                self.show_battery(battery())
            return GLib.SOURCE_CONTINUE

        def read_mic(self):
            volume = output("wpctl get-volume @DEFAULT_AUDIO_SOURCE@")
            live = bool(volume) and "MUTED" not in volume
            return live, mic_tip(output("wpctl inspect @DEFAULT_AUDIO_SOURCE@"), volume)

        def read_bluetooth(self):
            show = output("bluetoothctl show")
            return show, bluetooth_tip(show, output("bluetoothctl devices Connected"),
                                       lambda address: output(f"bluetoothctl info {shlex.quote(address)}"))

        def show_tile(self, name, glyph, color, text):
            if self.armed and self.armed[0] == name:
                return
            set_icon(self.tiles[name][0], glyph, color)
            self.tiles[name][1].set_label(text)

        def show_keyboard(self, name):
            # The tile has the short label, hovering it the compositor's full name with the variant.
            self.tiles["keyboard"][1].set_label(layout_label(name, cfg["layouts"]) or "Unknown")
            self.find("keyboard").set_tooltip_text("\n".join(filter(None, [name, "Click to change the layout"])))

        def show_weather(self, text):
            self.tiles["weather"][1].set_label(text or "Unavailable")
            self.find("weather").set_tooltip_text("\n".join(filter(None, [text, "Click to open wttr.in in the browser"])))

        def show_mic(self, result):
            live, tip = result
            self.find("mic").set_tooltip_text(tip)
            if live:
                self.show_tile("mic", "\U000f036c", "base0B", "Live")
            else:
                self.show_tile("mic", "\U000f036d", "base08", "Muted")

        def show_bluetooth(self, result):
            text, tip = result
            if cfg.get("bluetoothOpen"):
                tip += "\nClick to open the manager"
            if cfg.get("bluetoothToggle"):
                tip += f"\nRight click to turn it {'off' if 'Powered: yes' in text else 'on'}"
            self.find("bluetooth").set_tooltip_text(tip)
            if "Powered: yes" in text:
                self.show_tile("bluetooth", "\U000f00af", "base0D", "On")
            else:
                self.show_tile("bluetooth", "\U000f00b2", None, "Off")

        def show_airplane(self, state):
            mode, tip = state
            self.find("airplane").set_tooltip_text(tip or None)
            if mode == "airplane":
                self.show_tile("airplane", "\U000f001d", "base08", "On")
            elif mode == "wifi-off":
                self.show_tile("airplane", "\U000f092e", "base0A", "Wi-Fi off")
            else:
                self.show_tile("airplane", "\U000f001e", "base0C", "Off")

        def show_battery(self, bat):
            if not bat:
                return
            if bat["charging"]:
                glyph, color = "\U000f0084", "base0B"
            else:
                steps = ["\U000f008e", "\U000f007c", "\U000f007f", "\U000f0081", "\U000f0079"]
                glyph, color = steps[min(bat["capacity"] // 20, 4)], "base08" if bat["capacity"] <= LOW else "base0A"
            text = f"{bat['capacity']}%" + (f" · {bat['time']}" if bat["time"] else "")
            self.show_tile("battery", glyph, color, text)
            self.find("battery").set_tooltip_text(battery_tip(bat))
            self.health.set_label("" if bat["health"] is None else f"Health {bat['health']}%")

        def render(self, path, scale=2):
            width, height = self.box.get_width() + 2 * PADDING, self.box.get_height() + 2 * PADDING
            snapshot = Gtk.Snapshot()
            snapshot.scale(scale, scale)
            Gtk.WidgetPaintable.new(self.box).snapshot(snapshot, width, height)
            area = Graphene.Rect().init(0, 0, width * scale, height * scale)
            self.host.get_renderer().render_texture(snapshot.to_node(), area).save_to_png(path)

        def dump(self, path):
            rects = {}

            def walk(widget, name):
                ok, r = widget.compute_bounds(self.box)
                if ok:
                    rects[name] = [r.get_x(), r.get_y(), r.get_width(), r.get_height()]

            walk(self.box, "panel")
            child, headings = self.box.get_first_child(), 0
            while child:
                if child.has_css_class("heading"):
                    walk(child, f"heading{headings}")
                    headings += 1
                elif child.get_name() == "battery":
                    walk(child, "battery")
                else:
                    tile = child.get_first_child()
                    while tile:
                        walk(tile, tile.get_name())
                        tile = tile.get_next_sibling()
                child = child.get_next_sibling()
            ok, r = self.box.compute_bounds(self.host)
            screen = [self.host.get_width(), self.host.get_height()]
            origin = [r.get_x(), r.get_y()] if ok else None
            if os.environ.get("CC_RENDER"):
                self.render(os.environ["CC_RENDER"])
            Path(path).write_text(json.dumps({"screen": screen, "origin": origin, "rects": rects}))
            return GLib.SOURCE_REMOVE

    Panel().run([])


def main(argv=None):
    parser = argparse.ArgumentParser(prog="waybar-control-center")
    parser.add_argument("action", choices=["status", "toggle"])
    parser.add_argument("--config", required=True)
    parser.add_argument("--style")
    args = parser.parse_args(argv)
    cfg = json.loads(Path(args.config).read_text())
    if args.action == "status":
        status(cfg)
    else:
        panel(cfg, args.style)


if __name__ == "__main__":
    sys.exit(main())
