"""Waybar file shelf: the list behind the bar's drop target (shelf.c) and its popup.

`toggle` opens or closes the resident popup (a click on the bar icon, through waybar-panel).
`add URI...` and `dragged URI...` are what the bar icon reports: files dropped on it, and files that a
drag from it delivered.

Everything above `panel` is plain list logic and needs no GTK. Files are referenced by file:// URI and
never touched.

Test hook: XDG_STATE_HOME moves the list.
"""

import argparse
import fcntl
import importlib.util
import json
import os
import subprocess
import sys
import time
from contextlib import contextmanager
from pathlib import Path
from urllib.parse import quote_from_bytes, unquote_to_bytes, urlsplit

APP_ID = "dev.krit.WaybarShelf"
# On every drag the shelf starts, so the bar icon refuses its own files.
OWN_MIME = "application/x-waybar-shelf"
REMOVED_DAYS, REMOVED_MAX = 7, 500
VISIBLE_ROWS, ROW_HEIGHT, ROW_SPACING = 10, 34, 4
PADDING, CONTENT = 12, 336
# Transparent room around the panel for its shadow.
SIDE, TOP, BOTTOM = 16, 8, 20

EXTENSIONS = {
    "Images": "avif bmp gif heic ico jpeg jpg jxl png psd raw svg tif tiff webp xcf",
    "Videos": "avi flv m4v mkv mov mp4 mpeg mpg ogv ts webm wmv",
    "Audio": "aac aiff flac m4a mid midi mp3 oga ogg opus wav wma",
    "Documents": "csv doc docx epub htm html md odp ods odt pdf ppt pptx rtf tex txt xls xlsx",
    "Archives": "7z bz2 cbr cbz deb gz iso lz4 rar rpm tar tbz2 tgz txz xz zip zst",
}
CATEGORIES = (*sorted((*EXTENSIONS, "Folders")), "Various")  # alphabetical, the catch-all last
BY_EXTENSION = {ext: name for name, extensions in EXTENSIONS.items() for ext in extensions.split()}


def path_of(uri):
    """The local path of a file URI, or None."""
    parts = urlsplit(uri.strip())
    if parts.scheme != "file" or not parts.path.startswith("/"):
        return None
    return os.path.normpath(os.fsdecode(unquote_to_bytes(parts.path)))


def uri_of(path):
    """One spelling per path, whatever the source application escaped."""
    return "file://" + quote_from_bytes(os.fsencode(path))


def printable(path):
    """A path with undecodable bytes, made safe for a label."""
    return os.fsencode(path).decode("utf-8", "replace")


def name_of(uri):
    path = path_of(uri) or uri
    return printable(os.path.basename(path) or path)


def exists(item):
    return os.path.exists(path_of(item["uri"]) or "")


def category(item):
    if item.get("dir"):
        return "Folders"
    return BY_EXTENSION.get(name_of(item["uri"]).rpartition(".")[2].lower(), "Various")


def empty():
    return {"items": [], "removed": [], "undo": []}


def prune(state, now):
    """Only Recently removed expires. Undo never offers what has left it."""
    oldest = now - REMOVED_DAYS * 86400
    state["removed"] = [entry for entry in state["removed"] if entry["at"] >= oldest][:REMOVED_MAX]
    removed = {entry["uri"] for entry in state["removed"]}
    state["undo"] = [uri for uri in state.get("undo", []) if uri in removed]
    return state


def add(state, uris, now):
    """Newest first, one drop sorted by name. A file already held moves to the top and keeps its pin."""
    paths = dict.fromkeys(p for p in map(path_of, uris) if p)
    new = {uri_of(p): p for p in paths}
    old = {item["uri"]: item for item in state["items"]}
    batch = [{"uri": uri, "pinned": old.get(uri, {}).get("pinned", False), "added": now, "dir": os.path.isdir(path)}
             for uri, path in sorted(new.items(), key=lambda pair: (name_of(pair[0]).casefold(), pair[0]))]
    state["items"] = batch + [item for item in state["items"] if item["uri"] not in new]
    state["removed"] = [entry for entry in state["removed"] if entry["uri"] not in new]
    return prune(state, now)


def discard(state, uris, now, keep_pinned=True):
    """Move to Recently removed: a drag out and Clear keep pinned files, the row's own button does not."""
    uris = set(uris)
    gone = [item for item in state["items"] if item["uri"] in uris and not (keep_pinned and item["pinned"])]
    names = {item["uri"] for item in gone}
    state["items"] = [item for item in state["items"] if item["uri"] not in names]
    state["removed"] = ([{"uri": item["uri"], "at": now, "dir": item.get("dir", False)} for item in gone]
                        + [entry for entry in state["removed"] if entry["uri"] not in names])
    return prune(state, now)


def drag_out(state, uris, now):
    """A delivered drag; what it took off the shelf can be undone until the next one."""
    held = [item["uri"] for item in state["items"]]
    discard(state, uris, now)
    kept = {item["uri"] for item in state["items"]}
    state["undo"] = [uri for uri in held if uri not in kept]
    return prune(state, now)


def undo(state, now):
    return restore(state, state.get("undo", []), now)


def forget_undo(state):
    state["undo"] = []
    return state


def restore(state, uris, now):
    uris = set(uris)
    back = [entry for entry in state["removed"] if entry["uri"] in uris]
    held = {item["uri"] for item in state["items"]}
    state["items"] = [{"uri": e["uri"], "pinned": False, "added": now, "dir": e.get("dir", False)}
                      for e in back if e["uri"] not in held] + state["items"]
    state["removed"] = [entry for entry in state["removed"] if entry["uri"] not in uris]
    return prune(state, now)


def forget(state, uris, now):
    """Drop entries from Recently removed for good. The files themselves are never touched."""
    uris = set(uris)
    state["removed"] = [entry for entry in state["removed"] if entry["uri"] not in uris]
    return prune(state, now)


def pin(state, uri, pinned):
    for item in state["items"]:
        if item["uri"] == uri:
            item["pinned"] = pinned
    return state


def pin_all(state, uris, pinned):
    for uri in uris:
        pin(state, uri, pinned)
    return state


def state_dir():
    base = os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")
    return Path(base) / "waybar-shelf"


def load(now=None):
    path = state_dir() / "items.json"
    try:
        data = json.loads(path.read_text())
        state = {key: [entry for entry in data[key] if isinstance(entry["uri"], str)] for key in ("items", "removed")}
        state["undo"] = [uri for uri in data.get("undo", []) if isinstance(uri, str)]
        return prune(state, time.time() if now is None else now)
    except FileNotFoundError:
        return empty()
    except (ValueError, KeyError, TypeError):
        # Keep what cannot be read for the user instead of writing over it.
        os.replace(path, path.with_suffix(".bad"))
        return empty()


@contextmanager
def locked():
    """The list, saved on exit; the bar and the popup write it one at a time."""
    directory = state_dir()
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    with open(directory / "lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        state = load()
        yield state
        tmp = directory / "items.tmp"
        tmp.write_text(json.dumps(state, indent=1))
        os.replace(tmp, directory / "items.json")


def update(change, *args, **kwargs):
    with locked() as state:
        change(state, *args, **kwargs)


def types_held(items):
    """(category, count) of the categories present, alphabetically."""
    found = [category(item) for item in items]
    return [(name, found.count(name)) for name in CATEGORIES if name in found]


def shown(items, filters):
    return [item for item in items if not filters or category(item) in filters]


def remembered_filter(filters, items, closed_at):
    """The filter of the last time, unless its types are gone or new files arrived since."""
    if any(item["added"] > closed_at for item in items):
        return set()
    return set(filters) & {category(item) for item in items}


def click(selected, anchor, order, uri, shift=False, ctrl=False):
    """(selected, anchor) after a click on a row."""
    if shift and anchor in order:
        first, last = sorted((order.index(anchor), order.index(uri)))
        span = set(order[first:last + 1])
        return (selected | span if ctrl else span), anchor
    if ctrl:
        return selected ^ {uri}, uri
    return (set() if selected == {uri} else {uri}), uri


def target(items, selected):
    """What Drag and Clear act on: the selection, else everything shown."""
    return [item for item in items if item["uri"] in selected] or list(items)


def dragged_by(items, selected, uri):
    """A selected row takes the whole selection along."""
    return target(items, selected) if uri in selected else [item for item in items if item["uri"] == uri]


def drag_label(count, filters, selected):
    if selected:
        return f"Drag {count} selected"
    return f"Drag these {count}" if filters else f"Drag all {count}"


def uri_list(uris):
    return "".join(uri + "\r\n" for uri in uris).encode()


def clipboard_uris(paste):
    """File URIs copied to the clipboard, read with wl-paste."""
    try:
        run = subprocess.run([paste, "--type", "text/uri-list"], capture_output=True, timeout=3)
    except (OSError, subprocess.TimeoutExpired):
        return []
    if run.returncode:
        return []
    return [line for line in run.stdout.decode("utf-8", "replace").splitlines() if path_of(line)]


def surface_module():
    """control-center.py, for its smooth-corner outlines."""
    path = os.environ.get("SHELF_SURFACE") or Path(__file__).parent.parent / "control-center.py"
    spec = importlib.util.spec_from_file_location("control_center", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def monitor_file():
    """Where shelf.c notes the position of the monitor whose icon was clicked."""
    return Path(os.environ.get("XDG_RUNTIME_DIR", "/run/user/%d" % os.getuid())) / "waybar-shelf-monitor"


def panel(cfg, css_path):
    # libgtk4-layer-shell has to be loaded before libwayland-client, so before gi.
    from ctypes import CDLL

    CDLL(os.environ.get("CC_LAYER_SHELL", "libgtk4-layer-shell.so"))
    import cairo
    import gi

    # As in control-center.py: the portal handshake delays opening and nothing here needs it.
    os.environ["GDK_DEBUG"] = "no-portals"
    gi.require_version("Gtk", "4.0")
    gi.require_version("Gdk", "4.0")
    gi.require_version("Gtk4LayerShell", "1.0")
    gi.require_version("Gsk", "4.0")
    gi.require_version("Graphene", "1.0")
    from gi.repository import Gdk, Gio, GLib, Graphene, Gsk, Gtk, Pango
    from gi.repository import Gtk4LayerShell as Shell

    del os.environ["GDK_DEBUG"]

    colors = cfg["colors"]
    surface = surface_module()

    def rgba(name, alpha=1.0):
        c = Gdk.RGBA()
        c.parse(colors[name])
        c.alpha = alpha
        return c

    class Surface(Gtk.Box):
        def do_snapshot(self, snapshot):
            ok, box = self.compute_bounds(self)
            if ok:
                def path(inset):
                    builder = Gsk.PathBuilder()
                    points = surface.parallel_outline(box.get_width(), box.get_height(), surface.RADIUS,
                                                      PADDING, inset)
                    for i, (x, y) in enumerate(points):
                        (builder.line_to if i else builder.move_to)(box.get_x() + x, box.get_y() + y)
                    builder.close()
                    return builder.to_path()

                snapshot.save()
                snapshot.translate(Graphene.Point().init(0, 4))
                snapshot.push_blur(12)
                snapshot.append_fill(path(0), Gsk.FillRule.WINDING, rgba("panel", 0.45))
                snapshot.pop()
                snapshot.restore()
                snapshot.append_fill(path(0), Gsk.FillRule.WINDING, rgba("panel"))
                snapshot.append_stroke(path(0.5), Gsk.Stroke(1.0), rgba("line", 0.16))
            Gtk.Box.do_snapshot(self, snapshot)

    def label(text, *classes, **kwargs):
        w = Gtk.Label(label=text, **kwargs)
        for cls in classes:
            w.add_css_class(cls)
        return w

    def name_label(uri, *classes):
        return label(name_of(uri), *classes, xalign=0, hexpand=True, max_width_chars=1,
                     ellipsize=Pango.EllipsizeMode.MIDDLE)

    def button(text, action, *classes, **kwargs):
        b = Gtk.Button(label=text, **kwargs)
        for cls in classes:
            b.add_css_class(cls)
        b.set_focus_on_click(False)
        b.connect("clicked", lambda *_: action())
        return b

    class Popup(Gtk.Application):
        def __init__(self):
            super().__init__(application_id=APP_ID)
            self.window = None
            self.view = "files"
            self.filters, self.selected, self.anchor = set(), set(), None
            self.closed_at = self.scroll_to = 0.0
            self.dragging = self.stale = False
            self.scroller = self.paste_button = None

        def do_startup(self):
            Gtk.Application.do_startup(self)
            self.hold()
            close = Gio.SimpleAction.new("close", None)
            close.connect("activate", lambda *_: self.dismiss())
            self.add_action(close)
            provider = Gtk.CssProvider()
            provider.load_from_path(css_path)
            Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), provider,
                                                      Gtk.STYLE_PROVIDER_PRIORITY_USER + 100)
            state_dir().mkdir(mode=0o700, parents=True, exist_ok=True)
            self.watch = Gio.File.new_for_path(str(state_dir())).monitor_directory(Gio.FileMonitorFlags.NONE)
            self.watch.connect("changed", self.changed)
            self.build()

        def do_activate(self):
            # A second activation closes the popup.
            if self.window.get_visible():
                self.dismiss()
                return
            self.view, self.selected, self.anchor = "files", set(), None
            self.filters = remembered_filter(self.filters, load()["items"], self.closed_at)
            self.scroller, self.scroll_to = None, 0.0
            self.place()
            self.render()
            # Take the keyboard on opening so Esc works at once, then let it go again.
            Shell.set_keyboard_mode(self.window, Shell.KeyboardMode.EXCLUSIVE)
            self.window.present()
            GLib.timeout_add(200, self.release_keyboard)

        def release_keyboard(self):
            Shell.set_keyboard_mode(self.window, Shell.KeyboardMode.ON_DEMAND)
            return GLib.SOURCE_REMOVE

        def dismiss(self):
            # Hidden, not destroyed: a drag in progress keeps its source.
            if self.window.get_visible():
                self.closed_at = time.time()
                self.window.set_visible(False)
                update(forget_undo)

        def build(self):
            self.window = window = Gtk.ApplicationWindow(application=self)
            window.add_css_class("shelf")
            Shell.init_for_window(window)
            Shell.set_namespace(window, "waybar-shelf")
            Shell.set_layer(window, Shell.Layer.TOP)
            Shell.set_anchor(window, Shell.Edge.TOP, True)
            Shell.set_anchor(window, Shell.Edge.RIGHT, True)
            Shell.set_margin(window, Shell.Edge.TOP, max(cfg["top"] - TOP, 0))
            Shell.set_margin(window, Shell.Edge.RIGHT, max(cfg["right"] - SIDE, 0))
            # 0: stay below the bar.
            Shell.set_exclusive_zone(window, 0)
            # Never held exclusive: after a drop the target may open a menu, which a grab would close.
            Shell.set_keyboard_mode(window, Shell.KeyboardMode.ON_DEMAND)
            keys = Gtk.EventControllerKey()
            keys.connect("key-pressed", self.key)
            window.add_controller(keys)
            self.box = Surface(orientation=Gtk.Orientation.VERTICAL, spacing=10, margin_start=SIDE,
                               margin_end=SIDE, margin_top=TOP, margin_bottom=BOTTOM)
            self.box.add_css_class("panel")
            self.box.set_size_request(CONTENT + 2 * PADDING, -1)
            window.set_child(self.box)
            window.connect("realize", lambda *_: window.get_surface().connect_after("layout", self.shape))

        def place(self):
            try:
                x, y = (int(v) for v in monitor_file().read_text().split())
            except (OSError, ValueError):
                return
            monitors = Gdk.Display.get_default().get_monitors()
            for i in range(monitors.get_n_items()):
                area = monitors.get_item(i).get_geometry()
                if (area.x, area.y) == (x, y):
                    Shell.set_monitor(self.window, monitors.get_item(i))
                    return

        # The shadow's margin must not swallow clicks. After every layout: only then are the bounds known.
        def shape(self, native, *_):
            ok, r = self.box.compute_bounds(self.window)
            if ok and r.get_height():
                area = cairo.RectangleInt(int(r.get_x()), int(r.get_y()), int(r.get_width()), int(r.get_height()))
                native.set_input_region(cairo.Region(area))
                native.queue_render()

        def key(self, _controller, keyval, _code, modifiers):
            if keyval == Gdk.KEY_Escape:
                self.dismiss()
                return True
            if keyval in (Gdk.KEY_v, Gdk.KEY_V) and modifiers & Gdk.ModifierType.CONTROL_MASK:
                self.paste()
                return True
            return False

        def changed(self, _monitor, file, other, _event):
            if "items.json" in (file.get_basename(), other and other.get_basename()) and self.window.get_visible():
                self.refresh()

        def refresh(self):
            # Rebuilding under a running drag would drop its source widget.
            if self.dragging:
                self.stale = True
                return
            if self.scroller:
                self.scroll_to = self.scroller.get_vadjustment().get_value()
            self.render()

        def apply(self, change, *args, **kwargs):
            update(change, *args, time.time(), **kwargs)
            self.refresh()

        def paste(self):
            uris = clipboard_uris(cfg["paste"])
            if uris:
                self.apply(add, uris)
            elif self.paste_button:
                shown_button = self.paste_button
                shown_button.set_label("No files")
                GLib.timeout_add(1500, lambda: shown_button.set_label("Paste") or GLib.SOURCE_REMOVE)

        def render(self):
            while child := self.box.get_first_child():
                self.box.remove(child)
            self.scroller = self.paste_button = None
            state = load()
            if self.view == "removed" and not state["removed"]:
                self.view = "files"
            {"files": self.files_view, "types": self.types_view, "removed": self.removed_view}[self.view](state)
            # Back to the natural size after the content shrank.
            self.window.set_default_size(1, 1)

        def show_view(self, view):
            self.view, self.scroller, self.scroll_to = view, None, 0.0
            self.render()

        def rows(self, widgets):
            column = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=ROW_SPACING)
            for widget in widgets:
                column.append(widget)
            # Asked for outright: the window shrinks to the minimum, which for a scroller is next to nothing.
            limit = VISIBLE_ROWS * ROW_HEIGHT + (VISIBLE_ROWS - 1) * ROW_SPACING
            height = min(column.measure(Gtk.Orientation.VERTICAL, -1).natural, limit)
            self.scroller = Gtk.ScrolledWindow(child=column, min_content_height=height,
                                               hscrollbar_policy=Gtk.PolicyType.NEVER)
            self.box.append(self.scroller)
            adjustment, value = self.scroller.get_vadjustment(), self.scroll_to
            GLib.idle_add(lambda: adjustment.set_value(value))

        def row(self, *classes):
            box = Gtk.Box(spacing=4)
            box.add_css_class("row")
            for cls in classes:
                box.add_css_class(cls)
            box.set_size_request(-1, ROW_HEIGHT)
            return box

        def files_view(self, state):
            items = state["items"]
            # A type that ran empty leaves the filter.
            self.filters &= {category(item) for item in items}
            visible = shown(items, self.filters)
            self.selected &= {item["uri"] for item in visible}
            chosen = target(visible, self.selected)

            header = Gtk.Box(spacing=6)
            header.append(label(f"Shelf · {len(items)}", "title", xalign=0, hexpand=True))
            self.paste_button = button("Paste", self.paste, "action", tooltip_text="Add copied files (Ctrl+V)")
            header.append(self.paste_button)
            clearable = [item["uri"] for item in chosen if not item["pinned"]]
            if clearable:
                header.append(button(f"Clear {len(clearable)}", lambda: self.apply(discard, clearable), "action"))
            self.box.append(header)

            held = types_held(items)
            bar = Gtk.Box(spacing=6)
            if len(held) > 1:
                text = ", ".join(n for n, _ in held if n in self.filters) or "All types"
                bar.append(button(f"{text} ▾", lambda: self.show_view("types"), "action"))
                if self.filters:
                    bar.append(button("Show all types", self.show_all, "action"))
            if self.selected:
                unpinned = [item["uri"] for item in chosen if not item["pinned"]]
                # All pinned already: the same button lets them go.
                uris = unpinned or [item["uri"] for item in chosen]
                text = f"{'Pin' if unpinned else 'Unpin'} {len(uris)}"
                bar.append(button(text, lambda: self.pin_selected(uris, bool(unpinned)), "action"))
                bar.append(button("Deselect", self.deselect, "action"))
            else:
                held_pins = [item["uri"] for item in visible if item["pinned"]]
                if held_pins:
                    bar.append(button(f"Unpin all {len(held_pins)}", lambda: self.pin_selected(held_pins, False), "action"))
            if bar.get_first_child():
                self.box.append(bar)
            if not items:
                self.box.append(label("Drop files on the shelf icon", "dim", height_request=ROW_HEIGHT))
            else:
                self.rows([self.file_row(item, visible) for item in visible])
                ready = [item["uri"] for item in chosen if exists(item)]
                if ready:
                    handle = label(drag_label(len(ready), self.filters, self.selected), "handle")
                    self.drag_source(handle, lambda: ready)
                    self.box.append(handle)
            if state["undo"]:
                line = Gtk.Box(spacing=12, halign=Gtk.Align.CENTER)
                line.append(label(f"{len(state['undo'])} removed", "dim"))
                line.append(button("Undo", lambda: self.apply(undo), "action"))
                self.box.append(line)
            if state["removed"]:
                self.box.append(button("Recently removed ›", lambda: self.show_view("removed"), "more"))

        def file_row(self, item, visible):
            uri, present = item["uri"], exists(item)
            box = self.row(*(["selected"] if uri in self.selected else []), *([] if present else ["missing"]))
            pinned = item["pinned"]
            box.append(button("󰐃" if pinned else "󰤱", lambda: self.toggle_pin(uri, not pinned), "icon", "pin",
                              *(["pinned"] if pinned else []), tooltip_text="Unpin" if pinned else "Pin"))
            name = name_label(uri)
            name.set_tooltip_text(("" if present else "Missing: ") + printable(path_of(uri) or uri))
            box.append(name)
            box.append(button("✕", lambda: self.apply(discard, [uri], keep_pinned=False), "icon",
                              tooltip_text="Remove"))

            press = Gtk.GestureClick()
            press.connect("released", self.row_clicked, uri, [i["uri"] for i in visible])
            name.add_controller(press)
            if present:
                self.drag_source(name, lambda: [i["uri"] for i in dragged_by(visible, self.selected, uri)
                                                if exists(i)], icon=box)
            return box

        def pin_selected(self, uris, pinned):
            update(pin_all, uris, pinned)
            self.refresh()

        def toggle_pin(self, uri, pinned):
            update(pin, uri, pinned)
            self.refresh()

        def row_clicked(self, gesture, _n, _x, _y, uri, order):
            if self.dragging:
                return
            modifiers = gesture.get_current_event_state()
            self.selected, self.anchor = click(
                self.selected, self.anchor, order, uri,
                shift=bool(modifiers & Gdk.ModifierType.SHIFT_MASK),
                ctrl=bool(modifiers & Gdk.ModifierType.CONTROL_MASK))
            # The row is still delivering this event.
            GLib.idle_add(lambda: self.refresh())

        def drag_source(self, widget, uris, icon=None):
            source = Gtk.DragSource(actions=Gdk.DragAction.COPY)
            current = {"uris": [], "cancelled": False}

            def prepare(*_):
                current["uris"] = uris()
                if not current["uris"]:
                    return None
                return Gdk.ContentProvider.new_union([
                    Gdk.ContentProvider.new_for_bytes("text/uri-list", GLib.Bytes.new(uri_list(current["uris"]))),
                    Gdk.ContentProvider.new_for_bytes(OWN_MIME, GLib.Bytes.new(b"1"))])

            def begin(*_):
                self.dragging, current["cancelled"] = True, False
                source.set_icon(Gtk.WidgetPaintable.new(icon or widget), 0, 0)

            def cancel(*_):
                current["cancelled"] = True
                return False

            def end(*_):
                delivered = [] if current["cancelled"] else list(current["uris"])
                GLib.idle_add(self.drag_done, delivered)

            source.connect("prepare", prepare)
            source.connect("drag-begin", begin)
            source.connect("drag-cancel", cancel)
            source.connect("drag-end", end)
            widget.add_controller(source)

        def drag_done(self, delivered):
            stale, self.dragging, self.stale = self.stale, False, False
            if delivered:
                self.selected = set()
                self.apply(drag_out, delivered)
            elif stale:
                self.refresh()
            return GLib.SOURCE_REMOVE

        def back(self):
            self.box.append(button("‹ Back", lambda: self.show_view("files"), "action", halign=Gtk.Align.START))

        def types_view(self, state):
            self.back()
            items = state["items"]
            choices = [(None, "All types", len(items))] + [(n, n, count) for n, count in types_held(items)]
            widgets = []
            for name, text, count in choices:
                box = self.row(*(["selected"] if (name in self.filters if name else not self.filters) else []))
                box.append(label(text, xalign=0, hexpand=True))
                box.append(label(str(count), "dim"))
                press = Gtk.GestureClick()
                press.connect("released", self.type_clicked, name)
                box.add_controller(press)
                widgets.append(box)
            self.rows(widgets)
            if self.filters:
                self.box.append(button("Show all types", self.show_all, "action"))

        def deselect(self):
            self.selected, self.anchor = set(), None
            self.refresh()

        def show_all(self):
            self.filters, self.selected, self.anchor = set(), set(), None
            self.show_view("files")

        def type_clicked(self, gesture, _n, _x, _y, name):
            self.selected, self.anchor = set(), None
            if name and gesture.get_current_event_state() & Gdk.ModifierType.CONTROL_MASK:
                self.filters ^= {name}
            else:
                self.filters, self.view = {name} - {None}, "files"
            GLib.idle_add(lambda: self.render())

        def removed_view(self, state):
            self.back()
            widgets = []
            for entry in state["removed"]:
                uri = entry["uri"]
                box = self.row(*([] if exists(entry) else ["missing"]))
                box.append(name_label(uri))
                box.append(button("↩", lambda uri=uri: self.apply(restore, [uri]), "icon",
                                  tooltip_text="Restore"))
                widgets.append(box)
            self.rows(widgets)
            every = [entry["uri"] for entry in state["removed"]]
            bar = Gtk.Box(spacing=6, homogeneous=True)
            bar.append(button(f"Restore all {len(every)}", lambda: self.apply(restore, every), "action"))
            bar.append(self.confirm_button(f"Clear all {len(every)}", lambda: self.apply(forget, every)))
            self.box.append(bar)

        def confirm_button(self, text, action):
            """As in the control center: the first click arms it, a second within 3 s runs it."""
            def clicked():
                if armed.has_css_class("confirm"):
                    action()
                    return
                armed.set_label("Confirm?")
                armed.add_css_class("confirm")
                GLib.timeout_add_seconds(3, disarm)

            def disarm():
                armed.set_label(text)
                armed.remove_css_class("confirm")
                return GLib.SOURCE_REMOVE

            armed = button(text, clicked, "action")
            return armed

    Popup().run([])


def main(argv=None):
    parser = argparse.ArgumentParser(prog="waybar-shelf")
    commands = parser.add_subparsers(dest="action", required=True)
    toggle = commands.add_parser("toggle")
    toggle.add_argument("--config", required=True)
    toggle.add_argument("--style", required=True)
    for name in ("add", "dragged"):
        commands.add_parser(name).add_argument("uris", nargs="+")
    args = parser.parse_args(argv)
    if args.action == "toggle":
        panel(json.loads(Path(args.config).read_text()), args.style)
    else:
        update(add if args.action == "add" else drag_out, args.uris, time.time())


if __name__ == "__main__":
    sys.exit(main())
