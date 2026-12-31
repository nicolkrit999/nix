import calendar
import importlib.util
import json
import locale
import os
import subprocess
import sys
import tempfile
from datetime import date
from pathlib import Path
from unittest.mock import MagicMock, patch

SRC = sys.argv[1]
sys.modules["gi"] = None

spec = importlib.util.spec_from_file_location("calendar_popup", SRC)
cal = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cal)

failures = []
total = 0
work = Path(tempfile.mkdtemp(prefix="wcal-"))
MON, SAT, SUN = 0, 5, 6


def check(name, got, want):
    global total
    total += 1
    ok = got == want
    print(f"  {'PASS' if ok else 'FAIL'} {name}" + ("" if ok else f": want {want!r}, got {got!r}"))
    if not ok:
        failures.append(name)


def guarded(section):
    print(section.__doc__)
    try:
        section()
    except Exception as error:
        check(f"{section.__name__} ran to the end", repr(error), None)


def script(body):
    path = work / f"cmd{len(list(work.glob('cmd*')))}"
    path.write_text(f"#!/usr/bin/env bash\n{body}\n")
    path.chmod(0o755)
    return str(path)


monday_locale = script(f'echo "$LC_ALL|$*" >>{work}/locale.calls; printf "2\\n19971130\\n"')


def first_day():
    """first day of the week"""
    try:
        import gi  # noqa: F401
        blocked = False
    except ImportError:
        blocked = True
    check("control: the module was imported with gi blocked", blocked, True)
    for name, text, want in (("Sunday origin, first day 1", "1\n19971130\n", SUN),
                             ("Sunday origin, first day 2 is Monday", "2\n19971130\n", MON),
                             ("Monday origin, first day 1 is Monday", "1\n19971201\n", MON),
                             ("first day 7 is Saturday", "7\n19971130\n", SAT),
                             ("empty output", "", SUN), ("one value only", "2\n", SUN),
                             ("first day 0", "0\n19971201\n", SUN), ("first day 8", "8\n19971201\n", SUN),
                             ("garbage", "abc def", SUN), ("impossible origin date", "2\n19971399\n", SUN),
                             ("zero origin", "2\n0\n", SUN)):
        check(f"parse_first_weekday: {name}", cal.parse_first_weekday(text), want)
    check("first_weekday reads the command's answer", cal.first_weekday("xx_XX.UTF-8", monday_locale), MON)
    check("the command is asked for both values under the given locale",
          (work / "locale.calls").read_text().splitlines(), ["xx_XX.UTF-8|first_weekday week-1stday"])
    for name in (None, ""):
        with patch.object(cal.subprocess, "run", side_effect=AssertionError("command run")):
            check(f"locale {name!r}: Sunday without running a command", cal.first_weekday(name), SUN)
    check("missing command is Sunday", cal.first_weekday("C", str(work / "absent")), SUN)
    with patch.object(cal.subprocess, "run", side_effect=subprocess.TimeoutExpired("locale", 5)):
        check("hanging command is Sunday", cal.first_weekday("C", monday_locale), SUN)


def week_numbers():
    """week numbers"""
    check("week_start on each first day", [cal.week_start(date(2027, 1, 1), f) for f in (MON, SUN, SAT)],
          [date(2026, 12, 28), date(2026, 12, 27), date(2026, 12, 26)])
    check("week_start of a first day is itself", cal.week_start(date(2026, 12, 28), MON), date(2026, 12, 28))
    first_row = cal.month_weeks(2027, 1, MON)[0][0]
    check("Monday weeks: January 2027 starts on the row of 28 December", first_row, date(2026, 12, 28))
    check("Monday weeks: that row is ISO week 53 of 2026", cal.row_week_number(first_row, 2027, 1, MON), (2026, 53))
    check("Monday weeks: it reads the same in December", cal.row_week_number(first_row, 2026, 12, MON), (2026, 53))
    check("Monday weeks: 30 December 2024 is week 1 of 2025",
          cal.row_week_number(date(2024, 12, 30), 2024, 12, MON), (2025, 1))
    check("Sunday weeks: 27 Dec 2026 - 2 Jan 2027 is 52 in December",
          cal.row_week_number(date(2026, 12, 27), 2026, 12, SUN), (2026, 52))
    check("Sunday weeks: the same week is 0 in January",
          cal.row_week_number(date(2026, 12, 27), 2027, 1, SUN), (2027, 0))
    check("other first days count like %U", cal.week_number(date(2027, 1, 3), SAT), (2027, 1))
    check("a week outside the shown month is numbered from its first day",
          cal.row_week_number(date(2026, 6, 7), 2027, 1, SUN), (2026, 23))


S = cal.State
TODAY = date(2026, 12, 15)


def selection():
    """shared selection"""
    start = cal.initial(TODAY)
    check("opens on Month, on today's month, nothing stepped or picked", start, S(2026, 12, None, "month", None))
    jan = cal.step_month(start, 1)
    year = cal.set_view(jan, "year")
    check("Jan 2027 then Year shows 2027", (year.view, year.year), ("year", 2027))
    check("then Month shows January 2027", cal.set_view(year, "month"), S(2027, 1))
    picked = cal.pick_year(cal.toggle_picker(year), 2029)
    check("choosing 2029 in Year closes the grid", picked, S(2029, 1, view="year"))
    check("then Month shows January 2029", cal.set_view(picked, "month"), S(2029, 1))
    check("the year stepper keeps the month", cal.step_year(jan, 2), S(2029, 1))
    check("a month clicked in Year opens in Month", cal.pick_month(year, 7), S(2027, 7))
    check("month stepping crosses the year", cal.step_month(S(2027, 1), -1), S(2026, 12))
    check("control: today is not in January 2027", (TODAY.year, TODAY.month) == (2027, 1), False)
    check("Week shows the first week of another selected month", cal.selected_week(jan, TODAY, MON), date(2026, 12, 28))
    check("Week shows the current week in the current month", cal.selected_week(start, TODAY, MON), date(2026, 12, 14))
    check("first week follows the first day", cal.selected_week(jan, TODAY, SUN), date(2026, 12, 27))

    stepped = cal.step_week(jan, 2, TODAY, MON)
    check("stepping two weeks", (stepped.week, stepped.year, stepped.month), (date(2027, 1, 11), 2027, 1))
    tabbed = cal.set_view(cal.set_view(cal.set_view(stepped, "month"), "year"), "week")
    check("a stepped week survives tab switches", cal.selected_week(tabbed, TODAY, MON), date(2027, 1, 11))
    check("reselecting the same month keeps it", (cal.pick_month(stepped, 1).week, cal.pick_year(stepped, 2027).week),
          (date(2027, 1, 11), date(2027, 1, 11)))
    away = cal.step_month(stepped, 1)
    check("another month forgets it", (away.week, cal.selected_week(away, TODAY, MON)), (None, date(2027, 2, 1)))
    check("and it stays forgotten on the way back", cal.step_month(away, -1).week, None)
    check("another year forgets it", cal.step_year(stepped, 1).week, None)

    back = cal.step_week(jan, -1, TODAY, MON)
    check("a week belongs to the month it ends in", (back.year, back.month), (2026, 12))
    april = cal.step_week(S(2027, 3, date(2027, 3, 22)), 1, TODAY, MON)
    check("a week straddling two months belongs to the later one", (april.week, april.year, april.month),
          (date(2027, 3, 29), 2027, 4))
    eve = date(2026, 12, 31)
    there = cal.step_week(cal.initial(eve), 1, eve, MON)
    home = cal.step_week(there, -1, eve, MON)
    check("the week after New Year's is January 2027", (there.year, there.month), (2027, 1))
    check("the current week belongs to today's month, though it ends in the next",
          (home.week, home.year, home.month), (date(2026, 12, 28), 2026, 12))

    far = S(2029, 3, date(2029, 3, 12), "year", 2020)
    check("Today resets from anywhere and keeps the tab", cal.go_today(far, TODAY), S(2026, 12, view="year"))
    check("switching tabs closes the year grid", cal.set_view(far, "week").picker, None)
    check("the year grid opens at year - 5 and toggles closed",
          (cal.toggle_picker(start).picker, cal.toggle_picker(cal.toggle_picker(start)).picker), (2021, None))
    check("the year grid pages by 12", (cal.page_picker(far, 1).picker, cal.page_picker(far, -1).picker), (2032, 2008))
    low, high = S(cal.MIN_YEAR, 1), S(cal.MAX_YEAR, 12)
    check("month stepping stops at both limits", (cal.step_month(low, -1), cal.step_month(high, 1)), (low, high))
    check("week stepping stops at both limits",
          (cal.step_week(low, -5, TODAY, MON), cal.step_week(high, 5, TODAY, MON)), (low, high))
    check("year selection is clamped", (cal.step_year(low, -1).year, cal.step_year(high, 1).year),
          (cal.MIN_YEAR, cal.MAX_YEAR))
    check("the year grid is clamped",
          (cal.page_picker(S(2, 1, picker=2), -1).picker, cal.page_picker(S(9998, 1, picker=9980), 9).picker),
          (cal.MIN_YEAR, cal.MAX_YEAR - 11))
    check("the calendar is computable at both limits",
          [len(cal.month_weeks(y, m, SUN)) > 3 for y, m in ((cal.MIN_YEAR, 1), (cal.MAX_YEAR, 12))], [True, True])


def scrolling():
    """scroll wheel"""
    month = cal.initial(TODAY)
    week, year = cal.set_view(month, "week"), cal.set_view(month, "year")

    def scroll(state, delta, over=False):
        return cal.scroll(state, delta, over, TODAY, MON)

    check("Month view steps the month", (scroll(month, 1), scroll(month, -1)), (S(2027, 1), S(2026, 11)))
    check("Week view steps the week", (scroll(week, 1).week, scroll(week, -1).week), (date(2026, 12, 21), date(2026, 12, 7)))
    check("Year view steps the year", (scroll(year, 1).year, scroll(year, -1).year), (2027, 2025))
    check("over the year stepper steps the year", scroll(month, 1, True), S(2027, 12))
    for name, state in (("month", month), ("week", week), ("year", year)):
        opened = cal.toggle_picker(state)
        turned = scroll(opened, 1, True)
        check(f"open year grid pages ({name} view), selection untouched", (turned.picker, turned.year, turned.month),
              (2033, 2026, 12))


class Widget:
    def __init__(self, *args, **kwargs):
        self.kw, self.children, self.classes, self.handlers = kwargs, [], set(), {}
        self.controllers, self.visible, self.text = [], True, kwargs.get("label", "")
        if "child" in kwargs:
            self.children.append(kwargs["child"])

    @classmethod
    def new(cls, *args):
        return cls()

    def __getattr__(self, name):
        if name.startswith("__"):
            raise AttributeError(name)
        mock = MagicMock()
        setattr(self, name, mock)
        return mock

    def append(self, child):
        self.children.append(child)

    def attach(self, child, *_cell):
        self.children.append(child)

    add_overlay = append

    def set_child(self, child):
        self.children = [child]

    def get_child(self):
        return self.children[0]

    def get_first_child(self):
        return self.children[0] if self.children else None

    def remove(self, child):
        self.children.remove(child)

    def add_css_class(self, name):
        self.classes.add(name)

    def remove_css_class(self, name):
        self.classes.discard(name)

    def set_visible(self, visible):
        self.visible = visible

    def get_visible(self):
        return self.visible

    def set_label(self, text):
        self.text = text

    def connect(self, signal, handler, *extra):
        self.handlers[signal] = (handler, extra)

    def add_controller(self, controller):
        self.controllers.append(controller)


class App(Widget):
    instances = []

    def do_startup(self, *_args):
        pass

    def run(self, _argv):
        App.instances.append(self)


fake_gi = MagicMock()
repo = fake_gi.repository
for name in ("Box", "Button", "Label", "Grid", "Widget", "ApplicationWindow", "Overlay", "GestureClick",
             "EventControllerMotion", "EventControllerKey"):
    setattr(repo.Gtk, name, type(name, (Widget,), {}))
repo.Gtk.Widget = Widget
repo.Gtk.EventControllerScroll = type("EventControllerScroll", (Widget,), {})
repo.Gtk.Application = App

COLORS = {"panel": "#000000", "line": "#ffffff"}


class Frozen(date):
    now = (2026, 12, 15)

    @classmethod
    def today(cls):
        return cls(*cls.now)


def load_panel(**cfg):
    with patch.dict(sys.modules, {"gi": fake_gi, "gi.repository": repo}), patch("ctypes.CDLL"):
        cal.panel({"colors": COLORS, "top": 41, "locale": "C", "localeCommand": monday_locale, **cfg}, "popup.css")
    app = App.instances[-1]
    app.do_startup()
    return app


def activate(app, monitors=1, view=None):
    repo.Gdk.Display.get_default.return_value.get_monitors.return_value.get_n_items.return_value = monitors
    env = {} if view is None else {"CC_VIEW": view}
    with patch.dict(os.environ, env), patch.object(cal, "date", Frozen), patch("subprocess.Popen") as popen:
        for name in ("CC_VIEW", "CC_RENDER", "CC_GEOMETRY_DUMP"):
            if name not in env:
                os.environ.pop(name, None)
        app.do_activate()
    return [c.args[0] for c in popen.call_args_list]


def walk(widget):
    yield widget
    for child in widget.children:
        yield from walk(child)


def click(button):
    handler, extra = button.handlers["clicked"]
    with patch.object(cal, "date", Frozen):
        handler(button, *extra)


def button(app, text):
    return next(w for w in walk(app.box)
                if "clicked" in w.handlers and w.children and w.children[0].text == text)


def shown(app):
    """The active tab and the visible titles."""
    tab = [view for view, w in app.tabs.items() if "active" in w.classes]
    titles = []
    if app.month_stepper.visible:
        titles.append(app.month_label.text)
    if app.week_stepper.visible:
        titles.append(app.week_label.text)
    if app.year_stepper.visible:
        titles.append(app.year_button.get_child().text)
    if app.week_year.visible:
        titles.append(app.week_year.text)
    if app.range_stepper.visible:
        titles.append(app.range_button.get_child().text)
    return (tab[0] if len(tab) == 1 else tab, *titles)


def days(app, cls):
    return [int(w.text) for w in walk(app.body) if cls in w.classes]


def popup():
    """popup on a stubbed gi (no window, no process)"""
    app = load_panel()
    check("control: the popup was built on the stub", isinstance(app, App), True)
    check("the style sheet given on the command line is loaded",
          repo.Gtk.CssProvider.return_value.load_from_path.call_args.args, ("popup.css",))
    check("the first day of the week comes from the configured locale command", app.first, MON)
    check("opening spawns nothing", activate(app), [])
    check("opens on Month on today", shown(app), ("month", "December", "2026"))
    check("today is marked once", days(app, "today"), [15])
    check("days of the neighbouring months are marked outside", days(app, "outside")[:3], [30, 1, 2])
    check("the header starts on the locale's first day", app.body.children[0].children[0].text, "Mon")
    check("month rows carry week numbers", days(app, "weeknum"), [49, 50, 51, 52, 53])

    click(app.month_stepper.children[2])
    check("next month arrow", shown(app), ("month", "January", "2027"))
    click(app.tabs["year"])
    check("Year tab shows the selected year", shown(app), ("year", "2027"))
    check("the selected month is highlighted",
          ["selected" in cell.classes for cell in app.body.children[0].children], [True] + [False] * 11)
    click(app.tabs["month"])
    check("Month tab shows January 2027 again", shown(app), ("month", "January", "2027"))
    click(app.tabs["week"])
    check("Week tab shows the first week of that month", (shown(app), days(app, "day")[0]), (("week", "Week 53", "2026"), 28))
    click(app.week_stepper.children[2])
    check("next week arrow", (shown(app), days(app, "day")[0]), (("week", "Week 1", "2027"), 4))
    click(app.tabs["year"])
    click(app.year_button)
    check("the year title opens the year grid", shown(app), ("year", "2022 - 2033"))
    check("the current year is marked in the grid",
          [w.children[0].text for w in app.body.children[0].children if "current" in w.classes], ["2026"])
    click(app.range_stepper.children[2])
    check("grid arrow pages", shown(app), ("year", "2034 - 2045"))
    click(app.range_stepper.children[0])
    click(button(app, "2029"))
    check("choosing 2029 closes the grid", shown(app), ("year", "2029"))
    click(app.tabs["month"])
    check("Month then shows January 2029", shown(app), ("month", "January", "2029"))
    click(app.tabs["year"])
    click(app.year_stepper.children[0])
    click(app.body.children[0].children[6])
    check("a month clicked in Year opens in Month", shown(app), ("month", "July", "2028"))
    click(button(app, "Today"))
    check("Today returns", shown(app), ("month", "December", "2026"))
    click(app.tabs["week"])
    check("Week in the current month is the current week", (shown(app), days(app, "today")),
          (("week", "Week 51", "2026"), [15]))

    handler, _ = next(c for c in app.box.controllers if "scroll" in c.handlers).handlers["scroll"]

    def wheel(dy, over=False):
        app.year_hover.get_property = lambda _name: over
        with patch.object(cal, "date", Frozen):
            return handler(None, 0, dy), shown(app)

    click(app.tabs["month"])
    check("wheel down steps the month", wheel(1), (True, ("month", "January", "2027")))
    check("horizontal scroll is ignored", wheel(0), (False, ("month", "January", "2027")))
    check("wheel over the year steps the year", wheel(-1, True), (True, ("month", "January", "2026")))


def reopening():
    """closing and reopening"""
    app = load_panel(closeNotifications="close-cmd")
    check("opening spawns nothing, closing other panels is waybar-panel's job", activate(app), [])
    click(app.month_stepper.children[2])
    click(app.tabs["week"])
    click(app.week_stepper.children[2])
    windows = list(app.windows)
    check("control: the selection moved away from the opening state", app.state == cal.initial(TODAY), False)
    check("a second activation closes without spawning", (activate(app), app.windows), ([], []))
    check("and destroys its windows", [w.destroy.call_count for w in windows], [1])
    activate(app)
    check("reopening starts from a fresh state", (app.state, shown(app)),
          (cal.initial(TODAY), ("month", "December", "2026")))
    activate(app)
    app.state = cal.step_month(app.state, 5)
    with patch.object(Frozen, "now", (2027, 3, 2)):
        activate(app)
    check("reopening reads today again", shown(app), ("month", "March", "2027"))
    activate(app)
    for view, want in (("year", ("year", "2026")), ("month", ("month", "December", "2026")),
                       ("week", ("week", "Week 51", "2026")), ("years", ("month", "2021 - 2032")),
                       ("bogus", ("month", "December", "2026"))):
        activate(app, view=view)
        check(f"CC_VIEW={view}", shown(app), want)
        activate(app)


def dismissal():
    """dismissal"""
    app = load_panel()
    activate(app)
    window = app.windows[0]
    keys = next(c for c in window.controllers if "key-pressed" in c.handlers).handlers["key-pressed"][0]
    check("another key keeps it open", (keys(None, "a", 0, 0), len(app.windows)), (False, 1))
    check("Escape closes", (keys(None, repo.Gdk.KEY_Escape, 0, 0), app.windows), (True, []))

    def clicked(target):
        activate(app)
        win = app.windows[0]
        gesture = next(c for c in win.controllers if "pressed" in c.handlers)
        handler, extra = gesture.handlers["pressed"]
        win.pick = lambda *_: target(app.box)
        handler(gesture, 1, 0, 0, *extra)
        open_ = bool(app.windows)
        if open_:
            app.dismiss()
        return open_

    def widget(inside):
        def target(box):
            other = MagicMock()
            other.is_ancestor.side_effect = lambda ancestor: inside and ancestor is box
            return other
        return target

    check("a click on the popup keeps it open", clicked(lambda box: box), True)
    check("a click on a widget inside keeps it open", clicked(widget(True)), True)
    check("a click on the backdrop closes", clicked(widget(False)), False)
    check("a click on nothing closes", clicked(lambda _box: None), False)

    def focus(*states):
        activate(app)
        win = app.windows[0]
        for active in states:
            win.is_active = lambda active=active: active
            app.check_focus()
        open_ = bool(app.windows)
        if open_:
            app.dismiss()
        return open_

    check("losing the focus it had closes", focus(True, False), False)
    check("never focused stays open", focus(False), True)
    activate(app, monitors=2)
    check("one backdrop per monitor, the popup waits for the pointer", (len(app.windows), app.host), (2, None))
    second = app.windows[1]
    enter = next(c for c in second.controllers if "enter" in c.handlers).handlers["enter"][0]
    with patch.dict(os.environ):
        os.environ.pop("CC_GEOMETRY_DUMP", None)
        enter(None, 0, 0)
    check("the pointer's monitor gets the popup, below the bar",
          (app.host is second, app.box in second.get_child().children, app.box.set_margin_top.call_args.args),
          (True, True, (41,)))
    activate(app)


def closing_action():
    """close action and surfaces"""
    repo.Gio.reset_mock()
    app = load_panel()
    action = repo.Gio.SimpleAction.new.return_value
    check("a close action is registered on the application",
          (repo.Gio.SimpleAction.new.call_args.args, [c.args for c in app.add_action.call_args_list]),
          (("close", None), [(action,)]))
    signal_name, on_close = action.connect.call_args.args
    repo.Gtk4LayerShell.reset_mock()
    activate(app, monitors=2)
    check("every click catcher uses exclusive zone 0, so the bar stays clickable",
          [c.args[1] for c in repo.Gtk4LayerShell.set_exclusive_zone.call_args_list], [0, 0])
    on_close(action, None)
    check("activating close dismisses the open popup", (signal_name, app.windows), ("activate", []))
    on_close(action, None)
    check("activating close on a closed popup does not open it", app.windows, [])


def hooks():
    """test hooks"""
    app = load_panel()
    repo.GLib.timeout_add.reset_mock()

    def run(**env):
        repo.GLib.timeout_add.reset_mock()
        app.host, app.windows, app.box, app.body = None, [MagicMock()], MagicMock(), MagicMock()
        app.render = MagicMock()
        with patch.dict(os.environ, env):
            for name in ("CC_RENDER", "CC_GEOMETRY_DUMP"):
                if name not in env:
                    os.environ.pop(name, None)
            app.place(None)
            dumps = [c.args for c in repo.GLib.timeout_add.call_args_list if c.args[1] == app.dump]
            for args in dumps:
                app.host = MagicMock()
                app.host.get_width.return_value = app.host.get_height.return_value = 100
                rect = MagicMock()
                for getter in ("get_x", "get_y", "get_width", "get_height"):
                    getattr(rect, getter).return_value = 1.0
                app.box.compute_bounds.return_value = app.body.compute_bounds.return_value = (True, rect)
                args[1](*args[2:])
        return [a[2] for a in dumps], [c.args for c in app.render.call_args_list]

    dump_file, png = work / "geometry.json", str(work / "popup.png")
    check("hooks unset: nothing scheduled or rendered", run(), ([], []))
    check("CC_RENDER alone is inert", run(CC_RENDER=png), ([], []))
    check("control: inert runs wrote no dump", dump_file.exists(), False)
    check("CC_GEOMETRY_DUMP alone dumps, no render", run(CC_GEOMETRY_DUMP=str(dump_file)), ([str(dump_file)], []))
    check("the dump holds the popup and body rectangles",
          sorted(json.loads(dump_file.read_text())["rects"]) if dump_file.exists() else None, ["body", "panel"])
    check("both variables dump and render", run(CC_GEOMETRY_DUMP=str(dump_file), CC_RENDER=png),
          ([str(dump_file)], [(png,)]))


def entry():
    """entry point and surface module"""
    cfg = work / "calendar.json"
    cfg.write_text(json.dumps({"top": 7}))
    with patch.object(cal, "panel") as panel:
        cal.main(["toggle", "--config", str(cfg), "--style", "a.css"])
    check("toggle passes the parsed config and the style path", panel.call_args.args, ({"top": 7}, "a.css"))
    marker = work / "surface.py"
    marker.write_text("MARK = 'override'\n")
    with patch.dict(os.environ, {"CALENDAR_SURFACE": str(marker)}):
        check("CALENDAR_SURFACE names the surface module", getattr(cal.surface_module(), "MARK", None), "override")
    with patch.dict(os.environ):
        os.environ.pop("CALENDAR_SURFACE", None)
        surface = cal.surface_module()
    check("without it control-center.py provides the outlines",
          (hasattr(surface, "parallel_outline"), hasattr(surface, "RADIUS")), (True, True))


locale.setlocale(locale.LC_ALL, "C")
for section in (first_day, week_numbers, selection, scrolling, popup, reopening, dismissal, closing_action, hooks, entry):
    guarded(section)

print(f"\n{'FAILED ' + str(len(failures)) + ' of ' + str(total) if failures else 'All ' + str(total) + ' checks passed.'}")
sys.exit(1 if failures else 0)
