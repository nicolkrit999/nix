"""Waybar performance module: one JSON line, the figures in the tooltip.

Everything is detected while running, so the same module serves every host. A value the machine does not
report is left out, a line with no value is dropped. The icon follows the CPU and GPU temperatures only:
red from --cpu-hot (CPU) or HOT (GPU), orange from 10 °C below.
Test hooks: PERF_ROOT (fake /proc and /sys), PERF_DISK (path whose filesystem is shown).
"""

import argparse
import json
import os
import shutil
import subprocess
import time
from pathlib import Path

HOT, MARGIN = 90, 10
SAMPLE_SECONDS = 0.5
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
    total, idle = after[0] - before[0], after[1] - before[1]
    return min(max(round(100 * (total - idle) / total), 0), 100)


def celsius(millidegrees):
    return None if millidegrees is None else round(millidegrees / 1000)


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


def disk():
    path = os.environ.get("PERF_DISK", "/nix")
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


def collect():
    devices = cards()
    idle = {d: None if asleep(d) else idle_counters(d) for d in devices}
    before, start = cpu_times(), time.monotonic()
    time.sleep(SAMPLE_SECONDS)
    after, elapsed_ms = cpu_times(), (time.monotonic() - start) * 1000
    mem = memory()
    chosen = main_gpu([gpu(d, idle[d], elapsed_ms) for d in devices] + nvidia())
    return {"cpu": cpu_percent(before, after), "cpu_temp": cpu_temperature(), "mem": mem,
            "gpu": chosen, "disk": disk()}


def tooltip(data):
    def joined(*values):
        return " / ".join(v for v in values if v)

    def percent(value):
        return None if value is None else f"{value}%"

    def degrees(value):
        return None if value is None else f"{value} °C"

    mem, card = data["mem"], data["gpu"] or {}
    rows = [("CPU", joined(percent(data["cpu"]), degrees(data["cpu_temp"])))]
    rows.append(("GPU", joined(percent(card.get("busy")), degrees(card.get("temp")))))
    if card.get("used") is not None and (card.get("total") or 0) >= DEDICATED_BYTES:
        rows.append(("VRAM", amount(card["used"], card["total"])))
    if "MemTotal" in mem and "MemAvailable" in mem:
        rows.append(("RAM", amount(mem["MemTotal"] - mem["MemAvailable"], mem["MemTotal"])))
    if mem.get("SwapTotal") and "SwapFree" in mem:
        rows.append(("Swap", amount(mem["SwapTotal"] - mem["SwapFree"], mem["SwapTotal"])))
    if data["disk"]:
        used, total, share = data["disk"]
        rows.append(("Disk", f"{amount(used, total)} / {share}% used"))
    return "\n".join(f"{name:<7}{value}" for name, value in rows if value)


def level(data, cpu_hot=HOT):
    readings = [(data["cpu_temp"], cpu_hot), ((data["gpu"] or {}).get("temp"), HOT)]
    known = [(temp, hot) for temp, hot in readings if temp is not None]
    if any(temp >= hot for temp, hot in known):
        return "hot"
    return "warm" if any(temp >= hot - MARGIN for temp, hot in known) else "normal"


def main(argv=None):
    parser = argparse.ArgumentParser(prog="waybar-performance")
    parser.add_argument("--cpu-hot", type=int, default=HOT)
    args = parser.parse_args(argv)
    data = collect()
    state = level(data, args.cpu_hot)
    text = tooltip(data) or "No performance data"
    print(json.dumps({"text": state, "alt": state, "class": state, "tooltip": f"<tt>{text}</tt>"}))


if __name__ == "__main__":
    main()
