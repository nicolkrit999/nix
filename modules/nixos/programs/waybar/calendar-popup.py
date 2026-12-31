"""Waybar calendar popup: `toggle` opens or closes it, a right click on the bar clock.

The first `toggle` stays resident like control-center.py; the bar then only activates it over D-Bus.
Everything above `panel` is plain date logic and needs no GTK. Weekdays are Python's (Monday = 0).

Test hooks: CC_GEOMETRY_DUMP (write the laid-out widget rectangles as JSON), CC_RENDER (with it, also
save the popup alone as a PNG), CC_VIEW (open on "year", "month", "week" or the "years" grid).
"""

import argparse
import calendar
import importlib.util
import json
import locale
import os
import subprocess
import sys
import time
from dataclasses import dataclass, replace
from datetime import date, timedelta
from pathlib import Path

APP_ID = "dev.krit.WaybarCalendar"
VIEWS = ("year", "month", "week")
MONDAY, SUNDAY = 0, 6
# One year of margin, so the weeks around the first and last month stay representable.
MIN_YEAR, MAX_YEAR = 2, 9998
PICKER_SIZE = 12
PADDING, CONTENT = 12, 336


@dataclass(frozen=True)
class State:
    """The selection shared by all tabs. `week` is set only once a week was stepped to;
    `picker` is the first year of the open year grid."""

    year: int
    month: int
    week: date | None = None
    view: str = "month"
    picker: int | None = None


def parse_first_weekday(text):
    """The first day of the week from `locale first_weekday week-1stday`, the two values waybar reads.
    Sunday when they are missing or unreadable."""
    try:
        first, origin = (int(v) for v in text.split()[:2])
        if not 1 <= first <= 7:
            return SUNDAY
        return (date(origin // 10000, origin // 100 % 100, origin % 100).weekday() + first - 1) % 7
    except ValueError:
        return SUNDAY


def first_weekday(name, command="locale"):
    # An unknown locale makes `locale` answer with the C values, which also start on Sunday.
    if not name:
        return SUNDAY
    try:
        run = subprocess.run([command, "first_weekday", "week-1stday"], capture_output=True, text=True,
                             timeout=5, env={**os.environ, "LC_ALL": name})
    except (OSError, subprocess.TimeoutExpired):
        return SUNDAY
    return parse_first_weekday(run.stdout)


def week_start(day, first):
    return day - timedelta(days=(day.weekday() - first) % 7)


def week_number(day, first):
    """(year, number): ISO 8601 for Monday weeks, else strftime's Sunday-based %U."""
    if first == MONDAY:
        iso = day.isocalendar()
        return iso[0], iso[1]
    return day.year, int(day.strftime("%U"))


def row_week_number(start, year, month, first):
    """Number of the week beginning on `start` as shown in the given month: taken from its first day
    inside that month, so the week across New Year reads 52 in December and 0 in January (%U)."""
    days = (start + timedelta(days=i) for i in range(7))
    return week_number(next((d for d in days if (d.year, d.month) == (year, month)), start), first)


def month_weeks(year, month, first):
    return calendar.Calendar(first).monthdatescalendar(year, month)


def initial(today):
    return State(today.year, today.month)


def select(state, year, month):
    """Move the selection; a different month forgets the stepped week."""
    year = min(max(year, MIN_YEAR), MAX_YEAR)
    if (year, month) == (state.year, state.month):
        return state
    return replace(state, year=year, month=month, week=None)


def step_month(state, delta):
    year, month = divmod(state.year * 12 + state.month - 1 + delta, 12)
    if not MIN_YEAR <= year <= MAX_YEAR:
        return state
    return select(state, year, month + 1)


def step_year(state, delta):
    return select(state, state.year + delta, state.month)


def selected_week(state, today, first):
    """First day of the week the Week tab shows."""
    if state.week:
        return state.week
    current = (state.year, state.month) == (today.year, today.month)
    return week_start(today if current else date(state.year, state.month, 1), first)


def step_week(state, delta, today, first):
    start = selected_week(state, today, first) + timedelta(weeks=delta)
    end = start + timedelta(days=6)
    # A week belongs to the month it ends in (that month's first week), the current week to today's.
    owner = today if start <= today <= end else end
    if not MIN_YEAR <= owner.year <= MAX_YEAR:
        return state
    return replace(state, year=owner.year, month=owner.month, week=start)


def go_today(state, today):
    return replace(state, year=today.year, month=today.month, week=None, picker=None)


def set_view(state, view):
    return replace(state, view=view, picker=None)


def toggle_picker(state):
    start = None if state.picker is not None else max(state.year - 5, MIN_YEAR)
    return replace(state, picker=start)


def page_picker(state, delta):
    start = min(max(state.picker + delta * PICKER_SIZE, MIN_YEAR), MAX_YEAR - PICKER_SIZE + 1)
    return replace(state, picker=start)


def pick_year(state, year):
    return replace(select(state, year, state.month), picker=None)


def pick_month(state, month):
    """A month clicked in the Year view opens in the Month view."""
    return set_view(select(state, state.year, month), "month")


def scroll(state, delta, over_year, today, first):
    if state.picker is not None:
        return page_picker(state, delta)
    if over_year or state.view == "year":
        return step_year(state, delta)
    if state.view == "week":
        return step_week(state, delta, today, first)
    return step_month(state, delta)


def month_name(month):
    # %OB is the standalone form: some languages inflect the month inside a date.
    return time.strftime("%OB", (2001, month, 1, 0, 0, 0, 0, 1, 0))


def weekday_name(weekday):
    # 2001-01-01 was a Monday.
    return time.strftime("%a", (2001, 1, 1 + weekday, 0, 0, 0, weekday, 1 + weekday, 0))


def surface_module():
    """control-center.py, for its smooth-corner outlines."""
    path = os.environ.get("CALENDAR_SURFACE") or Path(__file__).with_name("control-center.py")
    spec = importlib.util.spec_from_file_location("control_center", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def panel(cfg, css_path):
    # libgtk4-layer-shell has to be loaded before libwayland-client, so before gi.
    from ctypes import CDLL

    CDLL(os.environ.get("CC_LAYER_SHELL", "libgtk4-layer-shell.so"))
    import gi

    # As in control-center.py: the portal handshake delays opening and nothing here needs it.
    os.environ["GDK_DEBUG"] = "no-portals"
    gi.require_version("Gtk", "4.0")
    gi.require_version("Gdk", "4.0")
    gi.require_version("Gtk4LayerShell", "1.0")
    gi.require_version("Gsk", "4.0")
    gi.require_version("Graphene", "1.0")
    from gi.repository import Gdk, Gio, GLib, Graphene, Gsk, Gtk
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

    def label(text="", *classes, width=-1, height=-1):
        w = Gtk.Label(label=str(text))
        for cls in classes:
            w.add_css_class(cls)
        w.set_size_request(width, height)
        w.set_halign(Gtk.Align.CENTER)
        w.set_valign(Gtk.Align.CENTER)
        return w

    class Popup(Gtk.Application):
        def __init__(self):
            super().__init__(application_id=APP_ID)
            self.windows = []
            self.host = None
            self.had_focus = False
            self.pending = 0

        def do_startup(self):
            Gtk.Application.do_startup(self)
            self.hold()
            close = Gio.SimpleAction.new("close", None)
            close.connect("activate", lambda *_: self.dismiss())
            self.add_action(close)
            # After GTK's own setlocale, so the names follow the bar's locale.
            try:
                locale.setlocale(locale.LC_TIME, cfg.get("locale") or "C")
            except locale.Error:
                locale.setlocale(locale.LC_TIME, "C")
            self.first = first_weekday(cfg.get("locale"), cfg.get("localeCommand", "locale"))
            provider = Gtk.CssProvider()
            provider.load_from_path(css_path)
            Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), provider,
                                                      Gtk.STYLE_PROVIDER_PRIORITY_USER + 100)

        def do_activate(self):
            # A second activation closes the popup.
            if self.windows:
                self.dismiss()
                return
            self.host, self.had_focus = None, False
            # A fresh state each time: closing discards the selection.
            self.today = date.today()
            self.state = initial(self.today)
            view = os.environ.get("CC_VIEW")
            if view in VIEWS:
                self.state = set_view(self.state, view)
            elif view == "years":
                self.state = toggle_picker(self.state)
            self.box = self.build()
            self.show()
            monitors = Gdk.Display.get_default().get_monitors()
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
            if self.pending:
                GLib.source_remove(self.pending)
                self.pending = 0
            windows, self.windows = self.windows, []
            for window in windows:
                window.destroy()

        def catcher(self, monitor):
            window = Gtk.ApplicationWindow(application=self)
            window.add_css_class("catcher")
            Shell.init_for_window(window)
            Shell.set_namespace(window, "waybar-calendar")
            Shell.set_monitor(window, monitor)
            Shell.set_layer(window, Shell.Layer.TOP)
            for edge in (Shell.Edge.TOP, Shell.Edge.BOTTOM, Shell.Edge.LEFT, Shell.Edge.RIGHT):
                Shell.set_anchor(window, edge, True)
            # 0: stay below the bar, so one click on it reaches the other modules.
            Shell.set_exclusive_zone(window, 0)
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

            window.connect("notify::is-active", lambda *_: GLib.timeout_add(100, self.check_focus))
            return window

        def place(self, window):
            if window is None:
                self.pending = 0
            if self.host is None and self.windows:
                self.host = window or self.windows[0]
                self.box.set_halign(Gtk.Align.CENTER)
                self.box.set_valign(Gtk.Align.START)
                self.box.set_margin_top(cfg["top"])
                self.host.get_child().add_overlay(self.box)
                Shell.set_keyboard_mode(self.host, Shell.KeyboardMode.EXCLUSIVE)
                if os.environ.get("CC_GEOMETRY_DUMP"):
                    GLib.timeout_add(1500, self.dump, os.environ["CC_GEOMETRY_DUMP"])
            return GLib.SOURCE_REMOVE

        def outside(self, _gesture, _n, x, y, window):
            target = window.pick(x, y, Gtk.PickFlags.DEFAULT)
            if target is None or not (target is self.box or target.is_ancestor(self.box)):
                self.dismiss()

        def key(self, _controller, keyval, _code, _state):
            if keyval == Gdk.KEY_Escape:
                self.dismiss()
                return True
            return False

        def check_focus(self):
            if any(w.is_active() for w in self.windows):
                self.had_focus = True
            elif self.had_focus:
                self.dismiss()
            return GLib.SOURCE_REMOVE

        def apply(self, change, *args):
            self.state = change(self.state, *args)
            self.show()

        def button(self, child, action, *classes):
            b = Gtk.Button()
            b.set_child(child if isinstance(child, Gtk.Widget) else Gtk.Label(label=str(child)))
            for cls in classes:
                b.add_css_class(cls)
            b.set_focus_on_click(False)
            b.connect("clicked", lambda *_: action())
            return b

        def stepper(self, parent, middle, step, width):
            box = Gtk.Box(halign=Gtk.Align.CENTER)
            box.append(self.button("‹", lambda: step(-1), "arrow"))
            middle.set_size_request(width, -1)
            box.append(middle)
            box.append(self.button("›", lambda: step(1), "arrow"))
            parent.append(box)
            return box

        def build(self):
            box = Surface(orientation=Gtk.Orientation.VERTICAL, spacing=10)
            box.add_css_class("panel")
            box.set_size_request(CONTENT + 2 * PADDING, -1)

            top = Gtk.Box(spacing=8)
            tabs = Gtk.Box(spacing=4, homogeneous=True, hexpand=True)
            self.tabs = {}
            for view in VIEWS:
                self.tabs[view] = self.button(view.title(), lambda view=view: self.apply(set_view, view), "tab")
                tabs.append(self.tabs[view])
            top.append(tabs)
            top.append(self.button("Today", lambda: self.apply(go_today, self.today), "tab", "today-button"))
            box.append(top)

            # The steppers outlive every redraw, so scrolling knows the pointer is still over the year.
            nav = Gtk.Box(spacing=8, halign=Gtk.Align.CENTER)
            box.append(nav)
            self.month_label = label()
            self.month_stepper = self.stepper(nav, self.month_label, lambda d: self.apply(step_month, d), 116)
            self.week_label = label()
            self.week_stepper = self.stepper(
                nav, self.week_label, lambda d: self.apply(step_week, d, self.today, self.first), 92)
            self.year_button = self.button("", lambda: self.apply(toggle_picker), "year")
            self.year_stepper = self.stepper(nav, self.year_button, lambda d: self.apply(step_year, d), 64)
            self.year_hover = Gtk.EventControllerMotion()
            self.year_stepper.add_controller(self.year_hover)
            self.week_year = label("", "title")
            nav.append(self.week_year)
            self.range_button = self.button("", lambda: self.apply(toggle_picker), "year")
            self.range_stepper = self.stepper(nav, self.range_button, lambda d: self.apply(page_picker, d), 128)

            self.body = Gtk.Box(halign=Gtk.Align.CENTER)
            box.append(self.body)

            wheel = Gtk.EventControllerScroll.new(
                Gtk.EventControllerScrollFlags.VERTICAL | Gtk.EventControllerScrollFlags.DISCRETE)
            wheel.connect("scroll", self.wheel)
            box.add_controller(wheel)
            return box

        def wheel(self, _controller, _dx, dy):
            if not dy:
                return False
            over_year = self.year_stepper.get_visible() and self.year_hover.get_property("contains-pointer")
            self.apply(scroll, 1 if dy > 0 else -1, over_year, self.today, self.first)
            return True

        def show(self):
            state = self.state
            picking = state.picker is not None
            for view, tab in self.tabs.items():
                (tab.add_css_class if view == state.view else tab.remove_css_class)("active")
            self.month_stepper.set_visible(not picking and state.view == "month")
            self.week_stepper.set_visible(not picking and state.view == "week")
            self.year_stepper.set_visible(not picking and state.view != "week")
            self.week_year.set_visible(not picking and state.view == "week")
            self.range_stepper.set_visible(picking)

            self.month_label.set_label(month_name(state.month))
            self.year_button.get_child().set_label(str(state.year))
            start = selected_week(state, self.today, self.first)
            week_year, number = row_week_number(start, state.year, state.month, self.first)
            self.week_label.set_label(f"Week {number}")
            self.week_year.set_label(str(week_year))
            if picking:
                self.range_button.get_child().set_label(f"{state.picker} - {state.picker + PICKER_SIZE - 1}")

            child = self.body.get_first_child()
            if child:
                self.body.remove(child)
            if picking:
                self.body.append(self.years_grid())
            elif state.view == "year":
                self.body.append(self.year_grid())
            elif state.view == "month":
                self.body.append(self.month_grid())
            else:
                self.body.append(self.week_grid(start))

        def day(self, day, size, *classes):
            if day == self.today:
                classes = (*classes, "today")
            return label(day.day, "day", *classes, width=size, height=size)

        def header(self, grid, size):
            for column in range(7):
                name = label(weekday_name((self.first + column) % 7), "dim", width=size)
                grid.attach(name, column, 0, 1, 1)

        def month_grid(self):
            state = self.state
            grid = Gtk.Grid(column_spacing=10, row_spacing=4)
            self.header(grid, 32)
            for row, week in enumerate(month_weeks(state.year, state.month, self.first), 1):
                for column, day in enumerate(week):
                    inside = day.month == state.month
                    grid.attach(self.day(day, 32, *([] if inside else ["outside"])), column, row, 1, 1)
                number = row_week_number(week[0], state.year, state.month, self.first)[1]
                grid.attach(label(number, "weeknum", width=32), 7, row, 1, 1)
            return grid

        def week_grid(self, start):
            grid = Gtk.Grid(column_spacing=14, row_spacing=4)
            self.header(grid, 34)
            for column in range(7):
                grid.attach(self.day(start + timedelta(days=column), 34), column, 1, 1, 1)
            return grid

        def year_grid(self):
            state = self.state
            months = Gtk.Grid(column_spacing=6, row_spacing=6, column_homogeneous=True)
            for month in range(1, 13):
                content = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2)
                content.append(label(month_name(month), "title"))
                days = Gtk.Grid(halign=Gtk.Align.CENTER)
                weeks = month_weeks(state.year, month, self.first)
                for row in range(6):
                    for column in range(7):
                        day = weeks[row][column] if row < len(weeks) else None
                        if day and day.month == month:
                            cell = self.day(day, 14, "mini")
                        else:
                            cell = label("", "mini", width=14, height=14)
                        days.attach(cell, column, row, 1, 1)
                content.append(days)
                classes = ["cell"] + (["selected"] if month == state.month else [])
                months.attach(self.button(content, lambda month=month: self.apply(pick_month, month), *classes),
                              (month - 1) % 3, (month - 1) // 3, 1, 1)
            return months

        def years_grid(self):
            grid = Gtk.Grid(column_spacing=8, row_spacing=8, column_homogeneous=True)
            grid.set_size_request(CONTENT, -1)
            for i in range(PICKER_SIZE):
                year = self.state.picker + i
                classes = ["cell"] + (["selected"] if year == self.state.year else [])
                if year == self.today.year:
                    classes.append("current")
                grid.attach(self.button(str(year), lambda year=year: self.apply(pick_year, year), *classes),
                            i % 3, i // 3, 1, 1)
            return grid

        def render(self, path, scale=2):
            width, height = self.box.get_width() + 2 * PADDING, self.box.get_height() + 2 * PADDING
            snapshot = Gtk.Snapshot()
            snapshot.scale(scale, scale)
            Gtk.WidgetPaintable.new(self.box).snapshot(snapshot, width, height)
            area = Graphene.Rect().init(0, 0, width * scale, height * scale)
            self.host.get_renderer().render_texture(snapshot.to_node(), area).save_to_png(path)

        def dump(self, path):
            rects = {}
            for name, widget in (("panel", self.box), ("body", self.body)):
                ok, r = widget.compute_bounds(self.box)
                if ok:
                    rects[name] = [r.get_x(), r.get_y(), r.get_width(), r.get_height()]
            ok, r = self.box.compute_bounds(self.host)
            screen = [self.host.get_width(), self.host.get_height()]
            origin = [r.get_x(), r.get_y()] if ok else None
            if os.environ.get("CC_RENDER"):
                self.render(os.environ["CC_RENDER"])
            Path(path).write_text(json.dumps({"screen": screen, "origin": origin, "rects": rects}))
            return GLib.SOURCE_REMOVE

    Popup().run([])


def main(argv=None):
    parser = argparse.ArgumentParser(prog="waybar-calendar")
    parser.add_argument("action", choices=["toggle"])
    parser.add_argument("--config", required=True)
    parser.add_argument("--style", required=True)
    args = parser.parse_args(argv)
    panel(json.loads(Path(args.config).read_text()), args.style)


if __name__ == "__main__":
    sys.exit(main())
