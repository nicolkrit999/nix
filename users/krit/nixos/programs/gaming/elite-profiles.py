"""Status, backup and editing of Xbox Elite Series 2 onboard profiles over USB."""

import argparse
import contextlib
import json
import os
import re
import signal
import sys
import time
import tomllib
from datetime import datetime
from pathlib import Path

# python -I leaves the script directory off sys.path.
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))

from eliteforge.controls import (
    BUTTON_CONTROLS,
    PADDLE_CONTROLS,
    TRIGGER_CONTROLS,
    CurvesLayout,
    GamepadButton,
    MappingLayout,
)
from eliteforge.gip import GIPCommand, GIPFrame, GIPOptions, VendorCommand
from eliteforge.profile import CurvePreset, SlotPages, StickCurve, StickSettings
from eliteforge.session import ControllerError
from eliteforge.usb_linux import LinuxEliteUSBController, scan_devices

SIGNALS = {signal.SIGINT, signal.SIGTERM, signal.SIGHUP}
SLOTS = (1, 2, 3)
INPUT_WAIT_SECONDS = 10
KEPT_BACKUPS = 5
BACKUP_FILE = re.compile(r"\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d-\d{6}\.(json|toml)")
# GIP "set device state: reset": the controller restarts and announces itself again.
STATE_RESET = b"\x07"
CONTROLS = PADDLE_CONTROLS + BUTTON_CONTROLS + TRIGGER_CONTROLS
PADDLE_LABELS = ("P1", "P2", "P3", "P4")
BUTTONS = {button.key: int(button) for button in GamepadButton}
# The keyboard keys EliteForge offers for triggers (src/types.ts TRIGGER_KEYBOARD_KEYS).
KEYS = {
    **{letter: 0x04 + i for i, letter in enumerate("ABCDEFGHIJKLMNOPQRSTUVWXYZ")},
    **{digit: 0x1E + i for i, digit in enumerate("1234567890")},
    **dict(zip(("Return", "Escape", "Backspace", "Tab", "Space"), range(0x28, 0x2D))),
    "LeftControl": 0xE0,
    "LeftShift": 0xE1,
    "LeftAlt": 0xE2,
    **{f"F{i + 1}": 0x3A + i for i in range(12)},
}
KEY_NAMES = {code: name for name, code in KEYS.items()}
# Only "default" matches the Xbox Accessories app; the app's other presets use different points.
PRESETS = {
    "default" if preset is CurvePreset.STANDARD else f"eliteforge-{preset.value}": preset for preset in CurvePreset
}
MOTORS = {"left_grip": 1, "right_grip": 0, "left_trigger": 3, "right_trigger": 2}
RANGES = {"left": MappingLayout.LEFT_TRIGGER_RANGE, "right": MappingLayout.RIGHT_TRIGGER_RANGE}
STICKS = {"left_stick": (0, 0x01), "right_stick": (2, 0x02)}
NEVER_SAVED = "flagged never saved; real contents shown"


class GuardedController(LinuxEliteUSBController):
    """Refuses to put any packet on the wire that is not on the allowlist."""

    def __init__(self, unlock=False, write=False, expected_serial=None):
        super().__init__(expected_serial=expected_serial, on_event=self._watch_slot)
        self.active_slot = None
        self.write = write
        self.vendor_allowed = {VendorCommand.READ_PAGE, VendorCommand.READ_NAME, VendorCommand.INIT_EXTENDED}
        if unlock or write:
            self.vendor_allowed.add(VendorCommand.UNLOCK)

    def _watch_slot(self, frame):
        if frame.command == GIPCommand.ELITE_INPUT and len(frame.payload) >= 16:
            self.active_slot = frame.payload[15] & 0x03

    def _allowed(self, raw):
        command, body = raw[0], raw[4:]
        if command == GIPCommand.ACK:
            return True
        if command == GIPCommand.VENDOR:
            if self.write and len(body) > 3 and body[0] == VendorCommand.WRITE_PAGE:
                return 0x20 <= body[1] <= 0x2B
            return bool(body) and body[0] in self.vendor_allowed
        if command == GIPCommand.RUMBLE:
            return len(body) == 9 and not any(body[2:6])
        power = (b"\x00", b"\x06", STATE_RESET) + ((b"\x05",) if self.write else ())
        return body in {
            GIPCommand.POWER: power,
            GIPCommand.LED: (b"\x00\x01\x14",),
            GIPCommand.AUTH_DONE: (b"\x01\x00",),
            GIPCommand.LED_PREVIEW: (b"\x01\x00\x00\x00\x00",),
        }.get(command, ())

    def _handle_disconnect(self):
        # The reset may drop the device; upstream's closing thread would race with our close().
        self._stop_event.set()

    def reannounce(self):
        """xone only creates the gamepad when the controller announces itself, which it did long ago."""
        with self._state_lock:
            self._restart_expected_until = None
        try:
            self.send(GIPFrame(GIPCommand.POWER, GIPOptions.SYSTEM, self.sequence.next(), STATE_RESET))
        except ControllerError:
            return
        time.sleep(0.5)

    def _write_raw(self, raw):
        if not self._allowed(raw):
            raise ControllerError.usb(f"packet guard blocked: {raw.hex(' ')}")
        super()._write_raw(raw)


def interrupt(signum, _frame):
    raise KeyboardInterrupt


def gamepad_present(root="/sys/class/input"):
    for event in Path(root).glob("event*"):
        try:
            ids = [(event / "device/id" / key).read_text().strip() for key in ("vendor", "product")]
        except OSError:
            continue
        if ids == ["045e", "0b00"]:
            return True
    return False


def wait_for_gamepad():
    deadline = time.monotonic() + INPUT_WAIT_SECONDS
    while not gamepad_present():
        if time.monotonic() >= deadline:
            print("warning: no gamepad input device, replug the cable", file=sys.stderr)
            return
        time.sleep(0.25)


@contextlib.contextmanager
def connection(**options):
    ctrl = GuardedController(**options)
    before = scan_devices()
    # xpad does not wait for an announce, and would not re-initialise a restarted controller.
    xone = (before.kernel_driver or "").startswith("xone")
    # Signals stay blocked until the try below can guarantee the driver reattach.
    signal.pthread_sigmask(signal.SIG_BLOCK, SIGNALS)
    try:
        ctrl.open()
        signal.pthread_sigmask(signal.SIG_UNBLOCK, SIGNALS)
        yield ctrl
    finally:
        signal.pthread_sigmask(signal.SIG_BLOCK, SIGNALS)
        try:
            was_open = ctrl.is_open
            if was_open and xone:
                ctrl.reannounce()
            ctrl.close()
        finally:
            signal.pthread_sigmask(signal.SIG_UNBLOCK, SIGNALS)
        if was_open:
            wait_for_gamepad()


def read(ctrl, probe):
    session = ctrl.session
    try:
        name = session.read_name()
    except ControllerError as err:
        print(f"warning: {err.message}", file=sys.stderr)
        name = None
    slot = session.probe_active_slot() if probe else None
    pages = {n: session.read_slot(n) for n in SLOTS}
    return {
        "serial": ctrl.serial_number,
        "name": name,
        "activeSlot": slot if probe else ctrl.active_slot,
        "pages": pages,
    }


def describe(page, control):
    code = page[control.mapping_offset]
    if control in TRIGGER_CONTROLS:
        if code == 0:
            return "default"
        if code != MappingLayout.CODE_SHIFT and page[MappingLayout.KEYBOARD_FLAGS] & MappingLayout.TRIGGER_KEYBOARD_FLAGS[control]:
            return f"key:{KEY_NAMES.get(code, f'0x{code:02X}')}"
    if code == MappingLayout.CODE_DISABLED:
        return "disabled"
    if code == MappingLayout.CODE_SHIFT:
        return "shift"
    return next((key for key, value in BUTTONS.items() if value == code), f"key:0x{code:02X}")


def default_code(control):
    if control in PADDLE_CONTROLS:
        return MappingLayout.DEFAULT_PADDLE_OUTPUTS[PADDLE_CONTROLS.index(control)]
    if control in TRIGGER_CONTROLS:
        return 0
    return int(control.native_button)


def normalize(control, value):
    """"default" on a button or paddle means its factory button."""
    if value != "default" or control in TRIGGER_CONTROLS:
        return value
    return factory_name(control)


def factory_name(control):
    return next(name for name, code in BUTTONS.items() if code == default_code(control))


def choices(control):
    if control in TRIGGER_CONTROLS:
        return ["default", "shift"] + [f"key:{name}" for name in KEYS]
    return ["default", "disabled", "shift", *BUTTONS]


def stick_curve(page, first_axis):
    offset = CurvesLayout.CURVE_OFFSETS[first_axis]
    return StickCurve.from_bytes(page[offset : offset + 6])


def settings(pages):
    mapping, curves = pages.normal_mapping, pages.normal_curves
    rumble = MappingLayout.RUMBLE_INTENSITY
    c = MappingLayout.COLOR
    result = {
        "remaps": {control.value: describe(mapping, control) for control in CONTROLS},
        "shift": {control.value: describe(pages.shift_mapping, control) for control in CONTROLS},
    }
    for name, (first_axis, bit) in STICKS.items():
        stick = StickSettings(curve=stick_curve(curves, first_axis))
        preset = next((label for label, value in PRESETS.items() if value == stick.preset), None)
        result[name] = {
            "curve": preset if preset else [[p.x, p.y] for p in stick.curve.points],
            "deadzone": stick.dead_zone,
            "invert_y": bool(curves[CurvesLayout.INVERSION] & bit),
        }
    result["trigger_range"] = {side: int(mapping[offset] / 255 * 100 + 0.5) for side, offset in RANGES.items()}
    result["light"] = {
        "color": "default" if mapping[MappingLayout.COLOR_FLAG] == 0xFF else "#" + mapping[c : c + 3].hex().upper(),
        "brightness": min(mapping[MappingLayout.BRIGHTNESS], 100),
    }
    result["vibration"] = {name: min(mapping[rumble + i], 100) for name, i in MOTORS.items()}
    return result


def is_int(value, top):
    return type(value) is int and 0 <= value <= top


def check_value(section, key, value):
    if section in ("remaps", "shift"):
        control = next(c for c in CONTROLS if c.value == key)
        # A button on a trigger or a raw key code can already be on the controller; plan() refuses new ones.
        if isinstance(value, str) and (
            value in choices(control) or value in BUTTONS or re.fullmatch(r"key:0x[0-9A-F]{2}", value)
        ):
            return None
        return "one of: " + ", ".join(choices(control))
    if key == "curve":
        if (isinstance(value, str) and value in PRESETS) or (
            isinstance(value, list)
            and len(value) == 3
            and all(isinstance(p, list) and len(p) == 2 and all(is_int(n, 255) for n in p) for p in value)
        ):
            return None
        return f"one of {', '.join(PRESETS)}, or three [x, y] points with values 0-255"
    if key == "invert_y":
        return None if type(value) is bool else "true or false"
    if key == "color":
        if isinstance(value, str) and (value == "default" or re.fullmatch(r"#[0-9a-fA-F]{6}", value)):
            return None
        return '"default" or "#RRGGBB"'
    top = StickSettings.MAX_DEAD_ZONE if key == "deadzone" else 100
    return None if is_int(value, top) else f"an integer 0-{top}"


def load_toml(path):
    with open(path, "rb") as handle:
        document = tomllib.load(handle)
    schema = settings(SlotPages.factory_default())
    errors, wanted = [], {}
    for profile, sections in document.items():
        if profile not in [f"profile{n}" for n in SLOTS] or not isinstance(sections, dict):
            errors.append(f"unknown key: {profile}")
            continue
        for section, keys in sections.items():
            if section in STICKS and isinstance(keys, dict) and keys.get("curve") == "standard":
                keys["curve"] = "default"
            if section not in schema or not isinstance(keys, dict):
                errors.append(f"unknown key: {profile}.{section}")
                continue
            for key, value in keys.items():
                where = f"{profile}.{section}.{key}"
                if key not in schema[section]:
                    errors.append(f"unknown key: {where}")
                elif expected := check_value(section, key, value):
                    errors.append(f"bad value for {where}: {value!r} (expected {expected})")
            if section in STICKS and isinstance(keys.get("curve"), list) and "deadzone" in keys:
                errors.append(f"{profile}.{section}: give deadzone only with a preset curve, not with points")
        wanted[int(profile[-1])] = sections
    if errors:
        raise ValueError("\n".join(errors))
    return wanted


def plan_assignments(current, wanted):
    controls = {c.value: c for c in CONTROLS}
    changes = {
        (layer, key): normalize(controls[key], value)
        for layer in ("remaps", "shift")
        for key, value in wanted.get(layer, {}).items()
        if normalize(controls[key], value) != current[layer][key]
    }
    for (layer, key), value in list(changes.items()):
        other = "shift" if layer == "remaps" else "remaps"
        if value == "shift":
            if changes.setdefault((other, key), "shift") != "shift":
                raise ValueError(f"{key}: a shift button must be shift in both layers")
        elif current[layer][key] == "shift":
            changes.setdefault((other, key), normalize(controls[key], "default"))
    for (layer, key), value in changes.items():
        control = controls[key]
        if value not in choices(control):
            raise ValueError(f"{layer}.{key}: cannot set {value!r}, expected one of: {', '.join(choices(control))}")
    if "shift" in changes.values():
        merged = {key: changes.get(("remaps", key), value) for key, value in current["remaps"].items()}
        if list(merged.values()).count("shift") > 1:
            raise ValueError("only one control can be the shift button; change the old one too")
    return changes


def assign(page, control, value):
    flag = MappingLayout.TRIGGER_KEYBOARD_FLAGS.get(control)
    if value == "default":
        code = default_code(control)
    elif value == "disabled":
        code = MappingLayout.CODE_DISABLED
    elif value == "shift":
        code = MappingLayout.CODE_SHIFT
    else:
        code = KEYS[value[4:]] if value.startswith("key:") else BUTTONS[value]
    page[control.mapping_offset] = code
    if flag is not None:
        page[MappingLayout.KEYBOARD_FLAGS] &= ~flag & 0xFF
        if value.startswith("key:"):
            page[MappingLayout.KEYBOARD_FLAGS] |= flag


def plan(pages, wanted):
    """Return the pages with only the differing settings patched in, or the input pages if none differ."""
    current = settings(pages)
    changed = {key: bytearray(value) for key, value in vars(pages).items()}
    mappings = (changed["normal_mapping"], changed["shift_mapping"])
    curve_pages = (changed["normal_curves"], changed["shift_curves"])

    for (layer, key), value in plan_assignments(current, wanted).items():
        control = next(c for c in CONTROLS if c.value == key)
        assign(mappings[layer == "shift"], control, value)

    def differing(section):
        return {k: v for k, v in wanted.get(section, {}).items() if v != current[section][k]}

    if differing("trigger_range"):
        raise ValueError("trigger_range is read-only for now: how the controller stores it is not verified")

    for name, (first_axis, bit) in STICKS.items():
        new = differing(name)
        if "curve" in new or "deadzone" in new:
            curve = new.get("curve")
            zone = wanted[name].get("deadzone", current[name]["deadzone"])
            if isinstance(curve, list):
                curve = StickCurve.from_bytes(bytes(n for point in curve for n in point))
            elif curve:
                curve = StickSettings.curve_with_dead_zone(PRESETS[curve].curve, zone)
            else:
                stick = StickSettings(curve=stick_curve(pages.normal_curves, first_axis))
                stick.dead_zone = zone
                curve = stick.curve
            for page in curve_pages:
                for axis in (first_axis, first_axis + 1):
                    offset = CurvesLayout.CURVE_OFFSETS[axis]
                    page[offset : offset + 6] = curve.to_bytes()
        if "invert_y" in new:
            for page in curve_pages:
                page[CurvesLayout.INVERSION] &= ~bit & 0xFF
                if new["invert_y"]:
                    page[CurvesLayout.INVERSION] |= bit

    light, vibration = differing("light"), differing("vibration")
    for page in mappings:
        if "brightness" in light:
            page[MappingLayout.BRIGHTNESS] = light["brightness"]
        if "color" in light and light["color"].upper() != current["light"]["color"].upper():
            default = light["color"] == "default"
            page[MappingLayout.COLOR_FLAG] = 0xFF if default else 0x00
            c = MappingLayout.COLOR
            page[c : c + 3] = bytes(3) if default else bytes.fromhex(light["color"][1:])
        for name, value in vibration.items():
            page[MappingLayout.RUMBLE_INTENSITY + MOTORS[name]] = value

    return SlotPages(**changed)


def comment(section, key):
    if section in ("remaps", "shift"):
        control = next(c for c in CONTROLS if c.value == key)
        if control in TRIGGER_CONTROLS:
            return "default | shift | key:A-Z, 0-9, Return, Escape, Backspace, Tab, Space, LeftControl, LeftShift, LeftAlt, F1-F12"
        label = f"{PADDLE_LABELS[PADDLE_CONTROLS.index(control)]}, " if control in PADDLE_CONTROLS else ""
        return f"{label}factory = {factory_name(control)}. default | disabled | shift | {' | '.join(BUTTONS)}"
    return {
        "curve": f"{' | '.join(PRESETS)} (eliteforge-* are NOT the Xbox app's presets) | [[x,y],[x,y],[x,y]] 0-255",
        "deadzone": f"0-{StickSettings.MAX_DEAD_ZONE}, recommended {StickSettings.RECOMMENDED_DEAD_ZONE}; preset curves only",
        "invert_y": "true | false",
        "left": "read-only: apply refuses changes",
        "right": "read-only: apply refuses changes",
        "color": '"default" (white) | "#RRGGBB"',
        "brightness": "0-100",
    }.get(key, "0-100")


def render(pages, comments):
    lines = []
    if comments:
        lines += [
            "# Apply with: elite-profiles apply FILE --dry-run",
            "# Only keys present in the file are changed; delete what you don't care about.",
        ]
    for slot, slot_pages in pages.items():
        lines.append(f"\n# Profile {slot}" + (f" ({NEVER_SAVED})" if slot_pages.is_blank else ""))
        uneven = any(
            stick_curve(page, axis) != stick_curve(slot_pages.normal_curves, first)
            for first, _ in STICKS.values()
            for axis in (first, first + 1)
            for page in (slot_pages.normal_curves, slot_pages.shift_curves)
        )
        if uneven:
            lines.append("# X/Y or shift-layer stick curves differ; changing a curve overwrites all of them.")
        for section, keys in settings(slot_pages).items():
            lines.append(f"[profile{slot}.{section}]")
            for key, value in keys.items():
                if key == "deadzone" and isinstance(keys["curve"], list):
                    continue
                line = f"{key} = {json.dumps(value)}"
                lines.append(f"{line:<32} # {comment(section, key)}" if comments else line)
    return "\n".join(lines) + "\n"


def backup_files(directory):
    return [f for f in directory.iterdir() if BACKUP_FILE.fullmatch(f.name) and f.is_file() and not f.is_symlink()]


def holds(path, serial, raw):
    try:
        document = json.loads(path.read_text())
        stored = {slot: entry["raw"] for slot, entry in document["slots"].items()}
        return document["serial"] == serial and stored == raw
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return False


def prune(directory, protected):
    files = backup_files(directory)
    kept = set(sorted({f.stem for f in files})[-KEPT_BACKUPS:])
    # A file named on the command line keeps its whole pair.
    kept |= {Path(p).resolve().stem for p in protected if Path(p).resolve().parent == directory.resolve()}
    for f in files:
        if f.stem not in kept:
            f.unlink()


def save_backup(result, given=()):
    """Return the path of a backup holding these pages, writing one only if the newest differs."""
    now = datetime.now().astimezone()
    data_home = os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share"
    directory = Path(data_home) / "elite-profiles/backups"
    directory.mkdir(parents=True, exist_ok=True)
    raw = {
        str(slot): {key: bytes(value).hex(" ") for key, value in pages.to_dict().items()}
        for slot, pages in result["pages"].items()
    }
    newest = max((f for f in backup_files(directory) if f.suffix == ".json"), default=None, key=lambda f: f.name)
    if newest and holds(newest, result["serial"], raw):
        path = newest
    else:
        path = directory / f"{now:%Y-%m-%d_%H-%M-%S-%f}.json"
        slots = {
            str(slot): {"raw": raw[str(slot)], "decoded": {"blank": pages.is_blank, **settings(pages)}}
            for slot, pages in result["pages"].items()
        }
        document = {"time": now.isoformat(), **{k: v for k, v in result.items() if k != "pages"}, "slots": slots}
        with path.open("x") as handle:
            json.dump(document, handle, indent=2)
            handle.write("\n")
    if not path.with_suffix(".toml").exists():
        with path.with_suffix(".toml").open("x") as handle:
            handle.write(render(result["pages"], comments=True))
    prune(directory, [path, *given])
    return path


def show_diff(current, targets):
    for slot, target in targets.items():
        old, new = current[slot], target
        print(f"Profile {slot}:")
        if old.is_blank:
            print(f"  {NEVER_SAVED}")
        before, after = settings(old), settings(new)
        for section, keys in after.items():
            for key, value in keys.items():
                if before[section][key] != value:
                    print(f"  {section}.{key}: {json.dumps(before[section][key])} -> {json.dumps(value)}")
        count = sum(x != y for k, v in vars(old).items() for x, y in zip(v, getattr(new, k)))
        print(f"  ({count} raw bytes change)")


def require_default(result):
    if result["activeSlot"] != 0:
        raise ControllerError.custom_profile_active()


def change(make_targets, dry_run, yes, given, expected_serial=None):
    with connection(unlock=not dry_run, expected_serial=expected_serial) as ctrl:
        first = read(ctrl, probe=not dry_run)
    targets = {slot: new for slot, new in make_targets(first["pages"]).items() if new != first["pages"][slot]}
    if not targets:
        print("nothing to change")
        return 0
    show_diff(first["pages"], targets)
    if dry_run:
        print("dry run: nothing written")
        return 0
    require_default(first)
    if not yes:
        try:
            answer = input("Write these changes to the controller? [y/N] ")
        except EOFError:
            answer = ""
        if answer.strip().lower() not in ("y", "yes"):
            print("aborted, nothing written")
            return 1

    with connection(write=True, expected_serial=first["serial"]) as ctrl:
        result = read(ctrl, probe=True)
        require_default(result)
        if result["pages"] != first["pages"]:
            raise ControllerError.usb("the profiles changed since the diff was shown, run again")
        path = save_backup(result, [given])
        print(f"backup: {path}")
        # An interrupted write could leave a half-written slot.
        signal.pthread_sigmask(signal.SIG_BLOCK, SIGNALS)
        try:
            for slot, pages in targets.items():
                ctrl.session.write_slot(slot, pages)
                print(f"profile {slot}: written and verified")
        except ControllerError:
            print(f"write failed; to go back: elite-profiles restore {path}", file=sys.stderr)
            raise
    return 0


def apply(path, dry_run, yes):
    wanted = load_toml(path)
    return change(lambda pages: {slot: plan(pages[slot], keys) for slot, keys in wanted.items()}, dry_run, yes, path)


def restore(path, dry_run, yes):
    with open(path) as handle:
        document = json.load(handle)
    try:
        targets = {}
        for slot, entry in document["slots"].items():
            pages = SlotPages.from_dict({key: bytes.fromhex(value) for key, value in entry["raw"].items()})
            if int(slot) not in SLOTS or not pages.is_valid:
                raise ValueError
            targets[int(slot)] = pages
        serial = document["serial"]
    except (KeyError, TypeError, AttributeError, ValueError):
        raise ValueError(f"{path} is not a valid elite-profiles backup") from None
    return change(lambda _: targets, dry_run, yes, path, expected_serial=serial)


def status():
    presence = scan_devices()
    print(f"USB:       {'connected' if presence.usb_connected else 'not connected'}")
    print(f"Bluetooth: {'connected' if presence.bluetooth_connected else 'not connected'}")
    if presence.usb_connected:
        print(f"product:   {presence.product}")
        print(f"serial:    {presence.serial}")
        print(f"driver:    {presence.kernel_driver or 'none'}")
        print(f"gamepad input device: {'yes' if gamepad_present() else 'no, replug the cable'}")
    return 0 if presence.usb_connected else 1


def backup(unlock):
    with connection(unlock=unlock) as ctrl:
        result = read(ctrl, probe=unlock)
    path = save_backup(result)
    active = result["activeSlot"]
    print(f"controller: {result['name'] or '(no name)'} [{result['serial']}]")
    labels = {None: "not checked (backup --unlock reads it)", 0: "default (no light)"}
    print(f"active profile: {labels.get(active, active)}")
    print(render(result["pages"], comments=False))
    print(f"backup: {path}\neditable: {path.with_suffix('.toml')}")
    return 0


def main():
    parser = argparse.ArgumentParser(prog="elite-profiles", description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("status", help="show whether the controller is connected (sysfs only)")
    backup_parser = commands.add_parser("backup", help="read all three profiles and save them")
    backup_parser.add_argument(
        "--unlock",
        action="store_true",
        help="also send the vendor unlock command, as EliteForge does; reports the active profile",
    )
    for command, metavar, text in (
        ("apply", "FILE", "write the settings of a TOML file to the profiles"),
        ("restore", "BACKUP.json", "write the raw pages of a backup back"),
    ):
        sub = commands.add_parser(command, help=text)
        sub.add_argument("file", metavar=metavar)
        sub.add_argument("--dry-run", action="store_true", help="only show the differences")
        sub.add_argument("--yes", action="store_true", help="do not ask for confirmation")
    args = parser.parse_args()

    for signum in SIGNALS:
        signal.signal(signum, interrupt)
    try:
        if args.command == "status":
            return status()
        if args.command == "backup":
            return backup(args.unlock)
        return (apply if args.command == "apply" else restore)(args.file, args.dry_run, args.yes)
    except (ControllerError, OSError, ValueError) as err:
        print(f"error: {getattr(err, 'message', err)}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("interrupted", file=sys.stderr)
        return 130


if __name__ == "__main__":
    sys.exit(main())
