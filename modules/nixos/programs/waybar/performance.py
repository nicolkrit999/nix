"""Waybar performance module: one JSON line, the figures in the tooltip, in sections CPU, GPU, Memory, Storage.

Everything is detected while running, so the same module serves every host. A value the machine does not
report is left out, a section with no value is dropped. The icon is red while any tooltip value is red, else
the default colour. Temperatures are green, orange, red: CPU red from --cpu-hot and GPU from HOT, orange from
10 °C below; drives at 95 % / 85 % of their temp1_max; RAM red from 70 °C, orange from 55 °C. Memory and disk
are orange from 85 % and red from 95 % of their size. CPU and GPU usage is never a warning, only marked from
85 %. Colours need all --color-* options. With --cpu-limit (hosts with the sensor panel) CPU and GPU use 95 %
and 85 % of the CPU, GPU edge and junction limits, and the sensors and GPU are the ones the panel reads.
--disks takes [{"label", "path", "temperature"}]; without it the one disk is "System", the filesystem of /nix.
Test hooks: PERF_ROOT (fake /proc and /sys), PERF_DISK (path whose filesystem is shown).
"""

import argparse
import html
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

# next to this script in the store, under services/ in the repo
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, "../../services/sensor-panel")]
import metrics
from metrics import SAMPLE_SECONDS, celsius, liquid_state, state_of, usage_state

HOT, MARGIN = 90, 10
RAM_MARKS = (70, 55)  # (red from, orange from), °C
# Less video memory than this is the slice an integrated GPU borrows from RAM.
DEDICATED_BYTES = 2 * 1024**3
CPU_SENSORS = ("k10temp", "zenpower", "coretemp", "cpu_thermal")


def root(path):
    return Path(os.environ.get("PERF_ROOT", "/")) / path


def read(path):
    try:
        return Path(path).read_text().strip()
    except (OSError, UnicodeDecodeError):
        return ""


def number(path):
    text = read(path)
    return int(text) if text.lstrip("-").isdigit() else None


def cpu_times():
    """(total, idle) jiffies of all cores, or None."""
    first = read(root("proc/stat")).split("\n")[0].split()
    if len(first) < 6 or first[0] != "cpu":
        return None
    values = [int(v) for v in first[1:9]]
    return sum(values), values[3] + values[4]


def cpu_percent(before, after):
    if not before or not after or after[0] <= before[0]:
        return None
    return metrics.busy_percent(after[0] - before[0], after[1] - before[1])


def cpu_temperature():
    sensors = {read(h / "name"): h for h in sorted(root("sys/class/hwmon").glob("hwmon*"))}
    for name in CPU_SENSORS:
        if name in sensors:
            # temp1 is the package (Intel) or control (AMD) temperature
            return celsius(number(sensors[name] / "temp1_input"))
    for zone in sorted(root("sys/class/thermal").glob("thermal_zone*")):
        if read(zone / "type") == "x86_pkg_temp":
            return celsius(number(zone / "temp"))
    return None


def sensor_temperature(selector):
    """The hwmon temperature "<chip name>/<label>"."""
    chip, _, label = selector.partition("/")
    for hwmon in sorted(root("sys/class/hwmon").glob("hwmon*")):
        if read(hwmon / "name") != chip:
            continue
        for path in sorted(hwmon.glob("temp*_label")):
            if read(path) == label:
                return celsius(number(str(path).removesuffix("_label") + "_input"))
    return None


def labelled_temperatures(device):
    """{label: (temperature, critical)} of an amdgpu card."""
    found = {}
    for path in device.glob("hwmon/hwmon*/temp*_label"):
        stem = str(path).removesuffix("_label")
        found[read(path)] = (celsius(number(stem + "_input")), celsius(number(stem + "_crit")))
    return found


def pinned_gpu(devices, pci, idle, elapsed_ms):
    for device in devices:
        if device.resolve().name != pci:
            continue
        card = gpu(device, idle[device], elapsed_ms)
        if not asleep(device):
            temps = labelled_temperatures(device)
            card["temp"], card["limit"] = temps.get("edge", (None, None))
            card["junction"], card["junction_limit"] = temps.get("junction", (None, None))
        return card
    return None


def memory():
    """{"MemTotal": bytes, ...} from /proc/meminfo."""
    found = {}
    for line in read(root("proc/meminfo")).split("\n"):
        parts = line.split()
        if len(parts) >= 2 and parts[1].isdigit():
            found[parts[0].rstrip(":")] = int(parts[1]) * 1024
    return found


def amount(used, total):
    """"14 / 61 GiB", in TiB from 1024 GiB on."""
    unit, size = ("TiB", 1024**4) if total >= 1024**4 else ("GiB", 1024**3)

    def fmt(value):
        scaled = value / size
        return "0" if value == 0 else f"{scaled:.0f}" if scaled >= 9.95 else f"{scaled:.1f}"

    return f"{fmt(used)} / {fmt(total)} {unit}"


def cards():
    return [c / "device" for c in sorted(root("sys/class/drm").glob("card[0-9]*")) if "-" not in c.name]


def asleep(device):
    # Reading a suspended GPU's sensors would wake it every few seconds.
    return read(device / "power/runtime_status") == "suspended"


def idle_counters(device):
    """Milliseconds the render engine has spent idle: Intel has no busy percentage."""
    for pattern in ("tile0/gt0/gtidle/idle_residency_ms", "../gt/gt0/rc6_residency_ms"):
        for path in device.glob(pattern):
            value = number(path)
            if value is not None:
                return value
    return number(device.parent / "gt/gt0/rc6_residency_ms")


def nvidia():
    """[(vram_total, {...})] from nvidia-smi, the proprietary driver has nothing in sysfs."""
    # nvidia-smi queries every NVIDIA card, so one asleep is enough to skip it.
    if not shutil.which("nvidia-smi") or any(read(d / "vendor") == "0x10de" and asleep(d) for d in cards()):
        return []
    query = "--query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total"
    try:
        out = subprocess.run(["nvidia-smi", query, "--format=csv,noheader,nounits"],
                             capture_output=True, text=True, timeout=3).stdout
    except (OSError, subprocess.TimeoutExpired):
        return []
    found = []
    for line in out.strip().split("\n"):
        values = [v.strip() for v in line.split(",")]
        if len(values) != 4:
            continue
        busy, temp, used, total = (int(v) if v.isdigit() else None for v in values)
        found.append({"busy": busy, "temp": temp,
                      "used": None if used is None else used * 1024**2,
                      "total": None if total is None else total * 1024**2})
    return found


def gpu(device, idle_before, elapsed_ms):
    if asleep(device):
        return {"busy": None, "temp": None, "used": None,
                "total": number(device / "mem_info_vram_total")}
    busy = number(device / "gpu_busy_percent")
    idle_after = idle_counters(device)
    if busy is None and idle_before is not None and idle_after is not None and elapsed_ms > 0:
        busy = min(max(round(100 * (1 - (idle_after - idle_before) / elapsed_ms)), 0), 100)
    temps = [number(p) for p in sorted(device.glob("hwmon/hwmon*/temp1_input"))]
    return {"busy": busy, "temp": celsius(temps[0]) if temps else None,
            "used": number(device / "mem_info_vram_used"), "total": number(device / "mem_info_vram_total")}


def main_gpu(gpus):
    """The dedicated card with the most memory, else the first that reports anything."""
    with_data = [g for g in gpus if any(g[k] is not None for k in ("busy", "temp", "used"))]
    return max(with_data, key=lambda g: g["total"] or 0) if with_data else None


def usage_of(path):
    """(used, total, percent) of the filesystem at `path`, or None."""
    try:
        s = os.statvfs(path)
    except OSError:
        return None
    total, used = s.f_blocks * s.f_frsize, (s.f_blocks - s.f_bfree) * s.f_frsize
    usable = used + s.f_bavail * s.f_frsize
    if total <= 0 or usable <= 0:
        return None
    # Rounded up, as df does.
    return used, total, -(-100 * used // usable)


def mount_sources():
    """{mount point: source}; a later mount over the same point wins."""
    lines = (line.split() for line in read(root("proc/mounts")).split("\n"))
    return {parts[1]: parts[0] for parts in lines if len(parts) > 1}


def drive_temperature(source):
    """(temperature, temp1_max) of the drive holding the device node `source`, found from the mount."""
    if not source.startswith("/dev/"):
        return None, None
    block = (root("sys/class/block") / root(source.lstrip("/")).resolve().name).resolve()
    while True:
        below = sorted(block.glob("slaves/*"))  # LUKS and other mappings
        if below:
            block = below[0].resolve()
        elif (block / "partition").exists():
            block = block.parent
        else:
            break
    for pattern in ("device/hwmon*/temp1_input", "device/hwmon/hwmon*/temp1_input"):
        for path in sorted(block.glob(pattern)):
            return celsius(number(path)), celsius(number(path.with_name("temp1_max")))
    return None, None


def disks(wanted):
    """One entry per disk. Configured ones must be mounted, or the parent filesystem would be shown."""
    if not wanted:
        wanted, mounts = [{"label": "System", "path": os.environ.get("PERF_DISK", "/nix")}], None
    else:
        mounts = mount_sources()
    found = []
    for disk in wanted:
        if mounts is not None and disk["path"] not in mounts:
            continue
        usage = usage_of(disk["path"])
        if not usage:
            continue
        temp, limit = drive_temperature(mounts[disk["path"]]) if disk.get("temperature") else (None, None)
        found.append({"label": disk["label"], "usage": usage, "temp": temp, "limit": limit})
    return found


def ram_temperature():
    """The hottest DDR5 stick."""
    temps = [number(h / "temp1_input") for h in root("sys/class/hwmon").glob("hwmon*") if read(h / "name") == "spd5118"]
    temps = [t for t in temps if t is not None]
    return celsius(max(temps)) if temps else None


def collect(cpu_sensor="", gpu_pci="", cpu_liquid="", gpu_liquid="", wanted_disks=()):
    devices = cards()
    idle = {d: None if asleep(d) else idle_counters(d) for d in devices}
    before, start = cpu_times(), time.monotonic()
    time.sleep(SAMPLE_SECONDS)
    after, elapsed_ms = cpu_times(), (time.monotonic() - start) * 1000
    mem = memory()
    if gpu_pci:
        chosen = pinned_gpu(devices, gpu_pci, idle, elapsed_ms)
    else:
        chosen = main_gpu([gpu(d, idle[d], elapsed_ms) for d in devices] + nvidia())
    cpu_temp = sensor_temperature(cpu_sensor) if cpu_sensor else cpu_temperature()
    return {"cpu": cpu_percent(before, after), "cpu_temp": cpu_temp, "mem": mem, "mem_temp": ram_temperature(),
            "gpu": chosen, "disks": disks(wanted_disks),
            "cpu_liquid": sensor_temperature(cpu_liquid) if cpu_liquid else None,
            "gpu_liquid": sensor_temperature(gpu_liquid) if gpu_liquid else None}


def temperature_marks(data, cpu_hot, cpu_limit):
    """(red from, orange from) of the CPU, the GPU and the GPU junction."""
    if cpu_limit is None:
        return (cpu_hot, cpu_hot - MARGIN), (HOT, HOT - MARGIN), None
    card = data["gpu"] or {}
    return (metrics.limit_marks(cpu_limit), metrics.limit_marks(card.get("limit") or metrics.EDGE_LIMIT),
            metrics.limit_marks(card.get("junction_limit") or metrics.JUNCTION_LIMIT))


def tooltip(data, cpu_hot=HOT, cpu_limit=None, colors=None):
    """(the text, whether any value in it is red)"""
    states = set()

    def paint(text, state):
        states.add(state)
        text = html.escape(text, quote=False)
        # None: the tooltip's own text colour
        return f"<span color='{colors[state]}'>{text}</span>" if colors and state else text

    def percent(value):
        return None if value is None else paint(f"{value}%", usage_state(value))

    def degrees(value, marks):
        return None if value is None else paint(f"{value} °C", state_of(value, marks))

    def liquid(value):
        return None if value is None else paint(f"{value} °C", liquid_state(value))

    def filled(share):
        state = state_of(share, metrics.SHARE_MARKS)
        return None if state == "normal" else state

    def used_of(used, total):
        share = 100 * used / total if total else 0
        return paint(amount(used, total), filled(share))

    mem, card = data["mem"], data["gpu"] or {}
    cpu_marks, gpu_marks, junction_marks = temperature_marks(data, cpu_hot, cpu_limit)
    junction = card.get("junction") if junction_marks else None
    vram = None
    if card.get("used") is not None and (card.get("total") or 0) >= DEDICATED_BYTES:
        vram = used_of(card["used"], card["total"])
    ram = swap = None
    if "MemTotal" in mem and "MemAvailable" in mem:
        ram = used_of(mem["MemTotal"] - mem["MemAvailable"], mem["MemTotal"])
    if mem.get("SwapTotal") and "SwapFree" in mem:
        swap = used_of(mem["SwapTotal"] - mem["SwapFree"], mem["SwapTotal"])

    # Storage columns are padded on the plain text, the colour markup has no width.
    drives = data.get("disks") or []
    amounts = [amount(*d["usage"][:2]) for d in drives]
    widest = max(map(len, amounts), default=0)
    storage = []
    for drive, size in zip(drives, amounts):
        share = drive["usage"][2]
        line = f"{size:<{widest}}  " + " " * (4 - len(f"{share}%")) + paint(f"{share}%", filled(share))
        if drive["temp"] is not None:
            state = state_of(drive["temp"], metrics.limit_marks(drive["limit"])) if drive["limit"] else None
            line += "  " + paint(f"{drive['temp']} °C", state)
        storage.append((drive["label"], line))

    sections = [
        ("CPU", [("Usage", percent(data["cpu"])), ("Die", degrees(data["cpu_temp"], cpu_marks)),
                 ("Liquid", liquid(data.get("cpu_liquid")))]),
        ("GPU", [("Usage", percent(card.get("busy"))), ("Edge", degrees(card.get("temp"), gpu_marks)),
                 ("Junction", None if junction is None else degrees(junction, junction_marks)),
                 ("Liquid", liquid(data.get("gpu_liquid"))), ("VRAM", vram)]),
        ("Memory", [("Usage", ram),
                    ("Temp", None if data.get("mem_temp") is None else degrees(data["mem_temp"], RAM_MARKS)),
                    ("Swap", swap)]),
        ("Storage", storage),
    ]
    sections = [(title, [row for row in rows if row[1]]) for title, rows in sections]
    width = max((len(label) + 2 for _, rows in sections for label, _ in rows), default=0)
    lines = []
    for title, rows in sections:
        if rows:
            lines.append(f"<b>{title}</b>")
            lines += [f"  {html.escape(label, quote=False):<{width}}{value}" for label, value in rows]
    return "\n".join(lines), "hot" in states


def level(red):
    return "hot" if red else "normal"


def main(argv=None):
    parser = argparse.ArgumentParser(prog="waybar-performance")
    parser.add_argument("--cpu-hot", type=int, default=HOT)
    parser.add_argument("--cpu-limit", type=int)
    parser.add_argument("--cpu-sensor", default="")
    parser.add_argument("--gpu-pci", default="")
    parser.add_argument("--cpu-liquid", default="")
    parser.add_argument("--gpu-liquid", default="")
    for name in ("ok", "warn", "hot"):
        parser.add_argument(f"--color-{name}", default="", help="base0B / base09 / base08")
    parser.add_argument("--color-busy", default="", help="base0E")
    parser.add_argument("--color-bg", default="", help="base00")
    parser.add_argument("--disks", type=json.loads, default=[], help="JSON list of label, path, temperature")
    args = parser.parse_args(argv)
    given = (args.color_ok, args.color_warn, args.color_hot, args.color_busy)
    colors = None
    if all(given) and args.color_bg:
        shades = metrics.status_colours(*map(metrics.rgb, given), metrics.rgb(args.color_bg))
        colors = {state: "#%02x%02x%02x" % shade for state, shade in shades.items()}
    data = collect(args.cpu_sensor, args.gpu_pci, args.cpu_liquid, args.gpu_liquid, args.disks)
    text, red = tooltip(data, args.cpu_hot, args.cpu_limit, colors)
    state = level(red)
    text = text or "No performance data"
    print(json.dumps({"text": state, "alt": state, "class": state, "tooltip": f"<tt>{text}</tt>"}))


if __name__ == "__main__":
    main()
