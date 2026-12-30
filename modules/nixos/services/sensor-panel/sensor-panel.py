"""Static sensor display on a non-desktop connector, leased from the Wayland compositor."""

import argparse
import ctypes as C
import fcntl
import glob
import mmap
import os
import re
import select
import signal
import struct
import subprocess
import sys
import time

from PIL import Image, ImageDraw, ImageFont
from pywayland.client import Display
from pywayland.protocol.drm_lease_v1 import WpDrmLeaseDeviceV1

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import metrics
from metrics import contrast, liquid_state, mix, state_of, usage_state

TICK = metrics.SAMPLE_SECONDS
RETRY = 5.0

ICON_CPU = "\uf4bc"
ICON_GPU = "\U000f08ae"
ICON_TEMP = "\uf2c9"
ICON_HOTSPOT = "\uf06d"
ICON_LIQUID = "\U000f058c"
ICON_LOAD = "\uf0e4"


def log(message):
    print(message, flush=True)


# --- KMS ---------------------------------------------------------------------
u32 = C.c_uint32
PREFERRED_MODE = 1 << 3


class Mode(C.Structure):
    _fields_ = [("clock", u32)] + [
        (n, C.c_uint16)
        for n in (
            "hdisplay", "hsync_start", "hsync_end", "htotal", "hskew",
            "vdisplay", "vsync_start", "vsync_end", "vtotal", "vscan",
        )
    ] + [("vrefresh", u32), ("flags", u32), ("type", u32), ("name", C.c_char * 32)]


class Resources(C.Structure):
    _fields_ = [
        ("count_fbs", C.c_int), ("fbs", C.POINTER(u32)),
        ("count_crtcs", C.c_int), ("crtcs", C.POINTER(u32)),
        ("count_connectors", C.c_int), ("connectors", C.POINTER(u32)),
    ]


class Connector(C.Structure):
    _fields_ = [
        (n, u32)
        for n in ("id", "encoder", "type", "type_id", "connection", "mmw", "mmh", "subpixel")
    ] + [("count_modes", C.c_int), ("modes", C.POINTER(Mode))]


class Crtc(C.Structure):
    _fields_ = [("crtc_id", u32), ("buffer_id", u32)]


def load_libdrm(path):
    drm = C.CDLL(path, use_errno=True)
    drm.drmModeGetResources.restype = C.POINTER(Resources)
    drm.drmModeGetConnector.restype = C.POINTER(Connector)
    drm.drmModeGetCrtc.restype = C.POINTER(Crtc)
    for name in ("Resources", "Connector", "Crtc"):
        getattr(drm, f"drmModeFree{name}").restype = None
    return drm


def iowr(nr, size):
    return (3 << 30) | (size << 16) | (ord("d") << 8) | nr


class Scanout:
    """One dumb buffer on the leased connector. Owns the lease fd."""

    def __init__(self, drm, fd):
        self.drm, self.fd, self.map = drm, fd, None
        self.failing = False
        try:
            self._setup()
        except Exception:
            self.close()
            raise

    def _setup(self):
        drm, fd = self.drm, self.fd
        res = drm.drmModeGetResources(fd)
        if not res:
            raise OSError("no KMS resources on the lease")
        try:
            if not res.contents.count_connectors or not res.contents.count_crtcs:
                raise OSError("lease holds no connector or CRTC")
            connector_id = res.contents.connectors[0]
            self.crtc = res.contents.crtcs[0]
        finally:
            drm.drmModeFreeResources(res)

        conn = drm.drmModeGetConnector(fd, connector_id)
        if not conn:
            raise OSError("cannot read the leased connector")
        try:
            modes = [conn.contents.modes[i] for i in range(conn.contents.count_modes)]
            if not modes:
                raise OSError("leased connector has no modes")
            preferred = next((m for m in modes if m.type & PREFERRED_MODE), modes[0])
            self.mode = Mode.from_buffer_copy(preferred)
        finally:
            drm.drmModeFreeConnector(conn)

        self.connector = u32(connector_id)
        self.width, self.height = self.mode.hdisplay, self.mode.vdisplay
        dumb = bytearray(struct.pack("4I2IQ", self.height, self.width, 32, 0, 0, 0, 0))
        fcntl.ioctl(fd, iowr(0xB2, len(dumb)), dumb)  # MODE_CREATE_DUMB
        handle, self.pitch, size = struct.unpack_from("2IQ", dumb, 16)
        fb = u32()
        if drm.drmModeAddFB(fd, self.width, self.height, 24, 32, self.pitch, handle, C.byref(fb)):
            raise OSError("AddFB failed")
        self.fb = fb.value
        mapping = bytearray(struct.pack("2IQ", handle, 0, 0))
        fcntl.ioctl(fd, iowr(0xB3, len(mapping)), mapping)  # MODE_MAP_DUMB
        self.map = mmap.mmap(fd, size, offset=struct.unpack_from("Q", mapping, 8)[0])

    def show(self, image):
        data = image.tobytes("raw", "BGRX")
        row = self.width * 4
        if self.pitch == row:
            self.map[: len(data)] = data
        else:
            for y in range(self.height):
                self.map[y * self.pitch : y * self.pitch + row] = data[y * row : (y + 1) * row]

    def ensure_mode(self):
        """(Re)apply the mode after a VT switch or resume."""
        crtc = self.drm.drmModeGetCrtc(self.fd, self.crtc)
        if crtc:
            current = crtc.contents.buffer_id
            self.drm.drmModeFreeCrtc(crtc)
            if current == self.fb:
                return
        failed = self.drm.drmModeSetCrtc(
            self.fd, self.crtc, self.fb, 0, 0, C.byref(self.connector), 1, C.byref(self.mode)
        )
        if failed and not self.failing:
            log(f"SetCrtc failed (errno {C.get_errno()}), retrying")
        self.failing = bool(failed)

    def revoked(self):
        res = self.drm.drmModeGetResources(self.fd)
        if not res:
            return True
        count = res.contents.count_connectors
        self.drm.drmModeFreeResources(res)
        return count == 0

    def close(self):
        if self.map is not None:
            self.map.close()
            self.map = None
        os.close(self.fd)


# --- Wayland lease -----------------------------------------------------------
def connector_free(name):
    return all(
        read_text(f"{path}/enabled") != "enabled"
        for path in glob.glob(f"/sys/class/drm/card*-{name}")
    )


def loginctl(*args):
    result = subprocess.run(
        ["loginctl", *args, "--value"], check=False, capture_output=True, text=True
    )
    return result.stdout.strip()


def session_active():
    """True while our user's Wayland session is in front, so its compositor is DRM master."""
    session = loginctl("show-seat", "seat0", "--property=ActiveSession")
    return bool(session) and (
        loginctl("show-session", session, "--property=User") == str(os.getuid())
        and loginctl("show-session", session, "--property=Type") == "wayland"
    )


class Leaser:
    def __init__(self, drm, connector_name):
        self.drm, self.name = drm, connector_name
        self.offers = {}  # connector proxy -> [device, name]
        self.lease = None
        self.scanout = None
        self.retry_at = 0.0
        self.display = Display()
        self.display.connect()
        registry = self.display.get_registry()
        registry.dispatcher["global"] = self._on_global
        self.registry = registry
        self.display.roundtrip()

    def _on_global(self, registry, name, interface, version):
        if interface == "wp_drm_lease_device_v1":
            device = registry.bind(name, WpDrmLeaseDeviceV1, 1)
            device.dispatcher["drm_fd"] = lambda _, fd: os.close(fd)
            device.dispatcher["connector"] = self._on_connector
            device.dispatcher["done"] = lambda _: None
            device.dispatcher["released"] = lambda _: None

    def _on_connector(self, device, connector):
        self.offers[connector] = [device, None]
        connector.dispatcher["name"] = lambda c, name: self.offers[c].__setitem__(1, name)
        connector.dispatcher["description"] = lambda *_: None
        connector.dispatcher["connector_id"] = lambda *_: None
        connector.dispatcher["done"] = lambda _: None
        connector.dispatcher["withdrawn"] = self._on_withdrawn

    def _on_withdrawn(self, connector):
        self.offers.pop(connector, None)
        connector.destroy()

    def _on_lease_fd(self, lease, fd):
        if lease is not self.lease:
            os.close(fd)
            return
        try:
            self.scanout = Scanout(self.drm, fd)
        except OSError as error:
            log(f"cannot use the lease: {error}")
            self.release()
            return
        log(f"leased {self.name} at {self.scanout.width}x{self.scanout.height}")

    def _on_finished(self, lease):
        if lease is self.lease:
            log("lease ended by the compositor")
            self.release()

    def release(self):
        if self.scanout:
            self.scanout.close()
            self.scanout = None
        if self.lease:
            self.lease.destroy()
            self.lease = None
        self.retry_at = time.monotonic() + RETRY

    def request(self):
        # Keep a held lease even if the connector is withdrawn: it stays valid.
        if self.lease or time.monotonic() < self.retry_at:
            return
        for connector, (device, name) in list(self.offers.items()):
            if name == self.name:
                if not (connector_free(name) and session_active()):
                    self.retry_at = time.monotonic() + RETRY
                    return
                request = device.create_lease_request()
                request.request_connector(connector)
                self.lease = request.submit()
                self.lease.dispatcher["lease_fd"] = self._on_lease_fd
                self.lease.dispatcher["finished"] = self._on_finished
                return

    def wait(self, timeout):
        """Handle Wayland events for up to `timeout` seconds. A lost compositor raises."""
        deadline = time.monotonic() + timeout
        while True:
            self.display.dispatch(block=False)
            self.display.flush()
            remaining = max(0.0, deadline - time.monotonic())
            if not select.select([self.display.get_fd()], [], [], remaining)[0]:
                return
            self.display.read()


# --- Sensors -----------------------------------------------------------------
def read_int(path):
    try:
        with open(path) as file:
            return int(file.read())
    except (OSError, ValueError):
        return None


def read_text(path):
    try:
        with open(path) as file:
            return file.read().strip()
    except OSError:
        return ""


class Sensor:
    """A hwmon temperature, found by chip name and label."""

    def __init__(self, chip, label, pci=""):
        self.chip, self.label, self.pci = chip, label, pci
        self.input = None

    @classmethod
    def parse(cls, selector):
        chip, _, label = selector.partition("/")
        return cls(chip, label)

    def _find(self):
        if not self.chip or not self.label:
            return None
        for hwmon in glob.glob("/sys/class/hwmon/hwmon*"):
            if read_text(f"{hwmon}/name") != self.chip:
                continue
            if self.pci and os.path.basename(os.path.realpath(f"{hwmon}/device")) != self.pci:
                continue
            for label in sorted(glob.glob(f"{hwmon}/temp*_label")):
                if read_text(label) == self.label:
                    return label.removesuffix("_label") + "_input"
        return None

    def _read(self, suffix):
        if self.input is None:
            self.input = self._find()
        if self.input is None:
            return None
        value = read_int(self.input.removesuffix("_input") + suffix)
        return metrics.celsius(value)

    def celsius(self):
        value = self._read("_input")
        if value is None:
            self.input = None  # hwmon numbering changes on driver reload
        return value

    def limit(self):
        return self._read("_crit")


class CpuLoad:
    def __init__(self):
        self.last = {}

    def sample(self):
        total_load, threads = 0, []
        with open("/proc/stat") as file:
            for line in file:
                if not line.startswith("cpu"):
                    break
                name, *fields = line.split()
                values = [int(v) for v in fields[:8]]
                idle, total = values[3] + values[4], sum(values)
                last_idle, last_total = self.last.get(name, (0, 0))
                self.last[name] = (idle, total)
                delta = total - last_total
                load = metrics.busy_percent(delta, idle - last_idle) or 0
                if name == "cpu":
                    total_load = load
                else:
                    threads.append(load)
        return total_load, threads


def main_monitors_on(panel, watched):
    """True while any watched (default: any other connected) connector is powered."""
    for path in glob.glob("/sys/class/drm/card*-*"):
        name = os.path.basename(path).partition("-")[2]
        if name == panel or name.startswith("Writeback"):
            continue
        if watched and name not in watched:
            continue
        if read_text(f"{path}/status") == "connected" and read_text(f"{path}/dpms") == "On":
            return True
    return False


class Sensors:
    def __init__(self, args):
        pci = args.gpu_pci_address
        self.cpu_limit = args.cpu_temp_limit
        self.cpu_die = Sensor.parse(args.cpu_temp_sensor)
        self.cpu_liquid = Sensor.parse(args.cpu_liquid_sensor)
        self.gpu_liquid = Sensor.parse(args.gpu_liquid_sensor)
        self.gpu_edge = Sensor("amdgpu" if pci else "", "edge", pci)
        self.gpu_junction = Sensor("amdgpu" if pci else "", "junction", pci)
        self.gpu_busy = f"/sys/bus/pci/devices/{pci}/gpu_busy_percent" if pci else ""
        self.load = CpuLoad()

    def sample(self):
        load, threads = self.load.sample()
        return (
            self.cpu_die.celsius(),
            self.cpu_liquid.celsius(),
            load,
            tuple(threads),
            self.gpu_edge.celsius(),
            self.gpu_edge.limit() or metrics.EDGE_LIMIT,
            self.gpu_junction.celsius(),
            self.gpu_junction.limit() or metrics.JUNCTION_LIMIT,
            self.gpu_liquid.celsius(),
            read_int(self.gpu_busy) if self.gpu_busy else None,
        )


# --- Drawing -----------------------------------------------------------------
def readable(colour, against, towards, target):
    """Pull `colour` towards `towards` until it stands out enough from `against`."""
    for step in range(11):
        candidate = mix(colour, towards, step / 10)
        if contrast(candidate, against) >= target:
            break
    return candidate


class Theme:
    """Colours from a base16 scheme; the status colours keep their meaning in every theme."""

    def __init__(self, path):
        with open(path) as file:
            found = re.findall(r"\b(base0[0-9A-F])\b\s*:\s*[\"']?#?([0-9a-fA-F]{6})", file.read())
        base = {name: tuple(bytes.fromhex(value)) for name, value in found}
        self.outer, self.card, self.text = base["base01"], base["base00"], base["base05"]
        self.label = mix(self.card, self.text, 0.8)
        self.accent = readable(base["base0D"], self.card, self.text, 3.0)
        self.empty = mix(self.card, self.text, 0.16)
        self.edge = mix(self.card, self.text, 0.45)
        self.lit = readable(base["base0D"], self.empty, self.text, 3.0)
        self.status = metrics.status_colours(
            base["base0B"], base["base09"], base["base08"], base["base0E"], self.card)

    def die(self, value, limit):
        return self.label if value is None else self.status[state_of(value, metrics.limit_marks(limit))]

    def liquid(self, value):
        return self.label if value is None else self.status[liquid_state(value)]

    def usage(self, value, default):
        if value is None:
            return self.label
        return self.status[usage_state(value)] if usage_state(value) else default


class Painter:
    """Designed on a 1024x600 canvas and scaled to the panel's mode."""

    def __init__(self, font_path, theme, cpu_limit):
        self.theme, self.cpu_limit = theme, cpu_limit
        self.fonts = {size: ImageFont.truetype(font_path, size) for size in (28, 34, 44, 52)}

    def _row(self, draw, x, y, icon, label, value, unit, colour):
        draw.text((x + 36, y), icon, font=self.fonts[44], fill=self.theme.accent, anchor="mm")
        draw.text((x + 76, y), label, font=self.fonts[28], fill=self.theme.label, anchor="lm")
        text = "--" if value is None else f"{value}{unit}"
        draw.text((x + 460, y), text, font=self.fonts[52], fill=colour, anchor="rm")

    def paint(self, data, size):
        (cpu, cpu_liquid, load, threads, edge, edge_limit,
         junction, junction_limit, gpu_liquid, busy) = data
        theme = self.theme
        image = Image.new("RGB", (1024, 600), theme.outer)
        draw = ImageDraw.Draw(image)
        for x, icon, title in ((16, ICON_CPU, "CPU"), (520, ICON_GPU, "GPU")):
            draw.rounded_rectangle((x, 16, x + 488, 584), 20, fill=theme.card)
            draw.text((x + 244, 54), f"{icon}  {title}", font=self.fonts[34], fill=theme.text, anchor="mm")

        self._row(draw, 16, 126, ICON_TEMP, "die", cpu, "°C", theme.die(cpu, self.cpu_limit))
        self._row(draw, 16, 198, ICON_LIQUID, "liquid", cpu_liquid, "°C", theme.liquid(cpu_liquid))
        self._row(draw, 16, 270, ICON_LOAD, "usage", load, "%", theme.usage(load, theme.text))

        if threads:
            columns = 8
            rows = (len(threads) + columns - 1) // columns
            cell_w, cell_h = 456 // columns, min(60, 250 // rows)
            for i, value in enumerate(threads):
                x = 32 + (i % columns) * cell_w
                y = 316 + (i // columns) * cell_h
                box = (x + 4, y + 4, x + cell_w - 4, y + cell_h - 4)
                if value < 3:
                    draw.rounded_rectangle(box, 8, fill=theme.empty, outline=theme.edge, width=2)
                else:
                    lit = theme.usage(value, theme.lit)
                    colour = mix(theme.empty, lit, 0.45 + 0.55 * value / 100)
                    draw.rounded_rectangle(box, 8, fill=colour, outline=lit, width=2)

        self._row(draw, 520, 140, ICON_TEMP, "edge", edge, "°C", theme.die(edge, edge_limit))
        self._row(draw, 520, 250, ICON_HOTSPOT, "junction", junction, "°C",
                  theme.die(junction, junction_limit))
        self._row(draw, 520, 360, ICON_LIQUID, "liquid", gpu_liquid, "°C", theme.liquid(gpu_liquid))
        self._row(draw, 520, 470, ICON_LOAD, "usage", busy, "%", theme.usage(busy, theme.text))
        track = (544, 516, 980, 552)
        draw.rounded_rectangle(track, 12, fill=theme.empty, outline=theme.edge, width=2)
        if busy:
            end = 544 + max(24, 436 * busy // 100)
            draw.rounded_rectangle((544, 516, end, 552), 12, fill=theme.usage(busy, theme.lit))

        return image if size == image.size else image.resize(size, Image.LANCZOS)


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connector", default="")
    parser.add_argument("--libdrm", default="libdrm.so.2")
    parser.add_argument("--font", required=True)
    parser.add_argument("--scheme", required=True, help="base16 scheme yaml")
    parser.add_argument("--main-connector", action="append", default=[])
    parser.add_argument("--cpu-temp-sensor", default="")
    parser.add_argument("--cpu-temp-limit", type=int, default=95)
    parser.add_argument("--cpu-liquid-sensor", default="")
    parser.add_argument("--gpu-pci-address", default="")
    parser.add_argument("--gpu-liquid-sensor", default="")
    parser.add_argument("--render", metavar="PNG", help="write one frame to a file and exit")
    return parser.parse_args()


def main():
    args = parse_args()
    sensors = Sensors(args)
    painter = Painter(args.font, Theme(args.scheme), sensors.cpu_limit)
    if args.render:
        sensors.sample()
        time.sleep(TICK)
        painter.paint(sensors.sample(), (1024, 600)).save(args.render)
        return
    if not args.connector:
        sys.exit("--connector is required")

    lock = open(f"{os.environ['XDG_RUNTIME_DIR']}/sensor-panel.lock", "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        sys.exit("another sensor-panel is already running")
    # Exit without tearing pywayland down (it can segfault); the kernel revokes the lease.
    signal.signal(signal.SIGTERM, lambda *_: os._exit(0))
    try:
        run(args, sensors, painter)
    except RuntimeError as error:
        log(f"lost the compositor: {error}")
        os._exit(1)


def run(args, sensors, painter):
    leaser = Leaser(load_libdrm(args.libdrm), args.connector)
    shown = None  # (scanout, data) currently in the buffer
    while True:
        leaser.request()
        scanout = leaser.scanout
        if scanout and scanout.revoked():
            leaser.release()
        elif scanout:
            on = main_monitors_on(args.connector, args.main_connector)
            frame = (scanout, sensors.sample() if on else None)
            if frame != shown:
                size = (scanout.width, scanout.height)
                image = painter.paint(frame[1], size) if on else Image.new("RGB", size)
                scanout.show(image)
                shown = frame
            scanout.ensure_mode()
        leaser.wait(TICK)


if __name__ == "__main__":
    main()
