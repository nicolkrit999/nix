import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

SRC, PANEL_SRC = sys.argv[1:3]
GIB, MIB = 1024**3, 1024**2
KIB_PER_GIB = 1024**2

# The fake clock makes the 1 s sample instant and exact; "after" is what the counters read once it elapsed.
HARNESS = r"""
import json, os, pathlib, runpy, sys, time, types
script, plan = sys.argv[1], json.loads(pathlib.Path(sys.argv[2]).read_text())
sys.argv = [script, *sys.argv[3:]]
clock = [100.0]
def sleep(seconds):
    clock[0] += seconds
    for path, text in plan["after"].items():
        pathlib.Path(path).write_text(text)
time.sleep, time.monotonic = sleep, lambda: clock[0]
def statvfs(path):
    usage = plan["disk"] if str(path) == os.environ["PERF_DISK"] else plan["disks"].get(str(path))
    if usage is None:
        raise OSError("no such filesystem")
    return types.SimpleNamespace(**usage)
os.statvfs = statvfs
log = open(plan["reads"], "a")
read_text = pathlib.Path.read_text
def logged(self, *a, **k):
    log.write(f"{self}\n")
    return read_text(self, *a, **k)
pathlib.Path.read_text = logged
runpy.run_path(script, run_name="__main__")
"""

failures = []
total = 0
work = Path(tempfile.mkdtemp(prefix="wperf-"))


def check(name, got, want):
    global total
    total += 1
    ok = got == want
    print(f"  {'PASS' if ok else 'FAIL'} {name}" + ("" if ok else f": want {want!r}, got {got!r}"))
    if not ok:
        failures.append(name)


def disk(total_gib, free_gib, avail_gib):
    return {"f_blocks": total_gib, "f_bfree": free_gib, "f_bavail": avail_gib, "f_frsize": GIB}


DISK = disk(100, 75, 70)


def stat(busy, idle):
    return f"cpu  {busy} 0 0 {idle} 0 0 0 0 0 0\ncpu0 1 2 3 4 5 6 7 8\n"


def meminfo(total=64, available=48, swap=8, swap_free=6):
    rows = {"MemTotal": total, "MemAvailable": available, "SwapTotal": swap, "SwapFree": swap_free}
    return "".join(f"{k}: {int(v * KIB_PER_GIB)} kB\n" for k, v in rows.items() if v is not None)


def amd(busy=None, temp=None, used=None, total=None, status="active"):
    files = {"device/power/runtime_status": status, "device/gpu_busy_percent": busy,
             "device/mem_info_vram_used": used, "device/mem_info_vram_total": total,
             "device/hwmon/hwmon7/temp1_input": None if temp is None else temp * 1000}
    return {k: v for k, v in files.items() if v is not None}


def machine(cards=(), cpu_temp=50, mem=None, stat_before=stat(100, 900), stat_after=stat(350, 1650),
            sensor="k10temp", extra=None):
    root = Path(tempfile.mkdtemp(dir=work))
    files = dict(extra or {})
    if stat_before is not None:
        files["proc/stat"] = stat_before
    files["proc/meminfo"] = meminfo() if mem is None else mem
    if cpu_temp is not None:
        files["sys/class/hwmon/hwmon0/name"] = "nvme"
        files["sys/class/hwmon/hwmon0/temp1_input"] = 99000
        files["sys/class/hwmon/hwmon1/name"] = sensor
        files["sys/class/hwmon/hwmon1/temp1_input"] = cpu_temp * 1000
    for i, card in enumerate(cards):
        pci = root / f"sys/devices/pci{i}"
        (pci).mkdir(parents=True)
        node = root / f"sys/class/drm/card{i}"
        node.mkdir(parents=True)
        (node / "device").symlink_to(pci)
        for name, value in card.items():
            files[f"sys/class/drm/card{i}/{name}"] = value
    for name, value in files.items():
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"{value}\n")
    after = {} if stat_after is None else {str(root / "proc/stat"): stat_after}
    return root, after


def nvidia_stub(lines, code=0):
    bin_dir = Path(tempfile.mkdtemp(dir=work))
    path = bin_dir / "nvidia-smi"
    path.write_text(f"#!{sys.executable}\nimport sys\nopen({str(bin_dir / 'calls')!r}, 'a').write(' '.join(sys.argv[1:]) + '\\n')\n"
                    f"sys.stdout.write({''.join(l + chr(10) for l in lines)!r})\nsys.exit({code})\n")
    path.chmod(0o755)
    return bin_dir


NO_NVIDIA = work / "empty-path"
NO_NVIDIA.mkdir()


def run(built=None, path=NO_NVIDIA, filesystem=DISK, residency=None, args=(), filesystems=None, **kwargs):
    root, after = built or machine(**kwargs)
    after = {**after, **{str(root / k): f"{v}\n" for k, v in (residency or {}).items()}}
    spec = root / "plan.json"
    reads = root / "reads"
    spec.write_text(json.dumps({"after": after, "disk": filesystem, "disks": filesystems or {}, "reads": str(reads)}))
    proc = subprocess.run(
        [sys.executable, "-I", "-B", "-c", HARNESS, SRC, str(spec), *args], capture_output=True, text=True, timeout=30,
        env={"PATH": str(path), "PERF_ROOT": str(root), "PERF_DISK": str(root / "disk")},
    )
    try:
        out = json.loads(proc.stdout)
    except ValueError:
        return {"class": f"rc={proc.returncode} {proc.stderr.strip()[-300:]}", "rows": {}, "names": [], "reads": [], "colours": {}}
    body = out["tooltip"].removeprefix("<tt>").removesuffix("</tt>")
    found, colours, names, section = {}, {}, [], ""
    for line in body.split("\n"):
        if line.startswith("<b>"):
            section = line.removeprefix("<b>").removesuffix("</b>")
        elif line.startswith("  "):
            label, value = line.split(None, 1)
            key = f"{section}.{label}"
            names.append(key)
            colours[key] = re.findall(r"<span color='(#[0-9a-f]{6})'>", value)
            found[key] = re.sub(r"<[^>]*>", "", value)
    return {**out, "body": body, "rows": found, "colours": colours, "names": names,
            "reads": [r.removeprefix(f"{root}/") for r in reads.read_text().splitlines()]}


def rows(out, *names):
    return tuple(out["rows"].get(n) for n in names)


FULL_CARD = amd(busy=42, temp=61, used=4 * GIB, total=16 * GIB)

print("full machine")
RAM_STICKS = {"sys/class/hwmon/hwmon3/name": "spd5118", "sys/class/hwmon/hwmon3/temp1_input": 41000,
              "sys/class/hwmon/hwmon4/name": "spd5118", "sys/class/hwmon/hwmon4/temp1_input": 44400}
FULL = ["CPU.Usage", "CPU.Die", "GPU.Usage", "GPU.Edge", "GPU.VRAM", "Memory.Usage", "Memory.Swap", "Storage.System"]
out = run(cards=[FULL_CARD])
check("rows by section, in order", out["names"], FULL)
check("layout without optional sensors (laptop-like)", out.get("body"),
      "<b>CPU</b>\n  Usage   25%\n  Die     50 °C\n<b>GPU</b>\n  Usage   42%\n  Edge    61 °C\n  VRAM    4.0 / 16 GiB\n"
      "<b>Memory</b>\n  Usage   16 / 64 GiB\n  Swap    2.0 / 8.0 GiB\n<b>Storage</b>\n  System  25 / 100 GiB   27%")
check("text, alt and class carry the level", (out.get("text"), out.get("alt"), out.get("class")), ("normal",) * 3)
check("tooltip is monospaced", (out.get("tooltip", "")[:4], out.get("tooltip", "")[-5:]), ("<tt>", "</tt>"))
check("the hottest RAM stick is shown after Memory usage",
      (run(extra=RAM_STICKS)["rows"].get("Memory.Temp"), run(extra=RAM_STICKS)["names"][-4:-2]),
      ("44 °C", ["Memory.Usage", "Memory.Temp"]))
check("sizes from 1024 GiB on are shown in TiB",
      run(filesystem=disk(2048, 1024, 1024))["rows"].get("Storage.System"), "1.0 / 2.0 TiB   50%")
for used, want in ((9.94, "9.9"), (9.96, "10"), (10, "10")):
    check(f"{used} GiB used is shown as {want}",
          run(mem=meminfo(swap=64, swap_free=64 - used))["rows"].get("Memory.Swap"), f"{want} / 64 GiB")
check("a total just under 10 GiB is shown as 10",
      run(mem=meminfo(swap=9.96, swap_free=9.96))["rows"].get("Memory.Swap"), "0 / 10 GiB")

print("configured disks")
MOUNTS = ("/dev/nvme3n1p2 /nix btrfs rw 0 0\n/dev/mapper/crypt /mnt/data/games btrfs rw 0 0\n"
          "/dev/sda1 /mnt/other ext4 rw 0 0")


def drives():
    """A plain NVMe partition and a mapped (LUKS-like) one, each with its own drive sensor."""
    built = machine(extra={"proc/mounts": MOUNTS})
    top = built[0]
    for name, temp in (("nvme3n1", 60000), ("nvme1n1", 71000)):
        block = top / f"sys/devices/{name}"
        (block / f"{name}p2").mkdir(parents=True)
        (block / f"{name}p2/partition").write_text("2\n")
        (block / "device/hwmon1").mkdir(parents=True)
        (block / "device/hwmon1/temp1_input").write_text(f"{temp}\n")
        (block / "device/hwmon1/temp1_max").write_text("82850\n")
    (top / "sys/devices/dm-0/slaves").mkdir(parents=True)
    (top / "sys/devices/dm-0/slaves/nvme1n1p2").symlink_to(top / "sys/devices/nvme1n1/nvme1n1p2")
    (top / "dev/mapper").mkdir(parents=True)
    (top / "dev/dm-0").write_text("")
    (top / "dev/nvme3n1p2").write_text("")
    (top / "dev/mapper/crypt").symlink_to(top / "dev/dm-0")
    (top / "sys/class/block").mkdir(parents=True)
    for name, target in (("nvme3n1p2", "nvme3n1/nvme3n1p2"), ("dm-0", "dm-0")):
        (top / "sys/class/block" / name).symlink_to(top / "sys/devices" / target)
    return built


def configured(temperature=True, extra=()):
    return (f"--disks={json.dumps([{'label': 'System', 'path': '/nix', 'temperature': temperature}, {'label': 'Games', 'path': '/mnt/data/games', 'temperature': temperature}, *extra])}",)


BOTH = {"/nix": disk(100, 75, 70), "/mnt/data/games": disk(2048, 1024, 1024)}
out = run(built=drives(), args=configured(), filesystems=BOTH)
check("one aligned row per disk with its own temperature", out.get("body", "").split("<b>Storage</b>\n")[-1],
      "  System  25 / 100 GiB    27%  60 °C\n  Games   1.0 / 2.0 TiB   50%  71 °C")
check("no temperature unless asked", run(built=drives(), args=configured(False), filesystems=BOTH)["rows"].get("Storage.Games"),
      "1.0 / 2.0 TiB   50%")
unmounted = ({"label": "Gone", "path": "/mnt/gone"},)
check("an unmounted disk has no row even if statvfs answers",
      run(built=drives(), args=configured(extra=unmounted), filesystems={**BOTH, "/mnt/gone": disk(1, 0, 0)})["names"][-2:],
      ["Storage.System", "Storage.Games"])

print("independent values")
check("CPU without a sensor keeps the load alone", rows(run(cpu_temp=None), "CPU.Usage", "CPU.Die"), ("25%", None))
check("CPU without /proc/stat keeps the temperature alone",
      rows(run(stat_before=None, stat_after=None), "CPU.Usage", "CPU.Die"), (None, "50 °C"))
gone = run(cpu_temp=None, stat_before=None, stat_after=None)
check("a section with no rows loses its header", ("<b>CPU</b>" in gone["body"], "<b>GPU</b>" in gone["body"]), (False, False))
check("GPU without a load keeps the temperature alone",
      rows(run(cards=[amd(temp=55)]), "GPU.Usage", "GPU.Edge", "GPU.VRAM"), (None, "55 °C", None))
check("GPU without a temperature keeps the load alone", rows(run(cards=[amd(busy=7)]), "GPU.Usage", "GPU.Edge"), ("7%", None))
check("VRAM alone keeps the GPU section", [n for n in run(cards=[amd(used=GIB, total=8 * GIB)])["names"] if n.startswith("GPU")],
      ["GPU.VRAM"])
check("RAM without MemAvailable vanishes alone", rows(run(mem=meminfo(available=None)), "Memory.Usage", "Memory.Swap"),
      (None, "2.0 / 8.0 GiB"))
check("Swap without SwapFree vanishes alone", rows(run(mem=meminfo(swap_free=None)), "Memory.Usage", "Memory.Swap"),
      ("16 / 64 GiB", None))
check("no swap line without swap", run(mem=meminfo(swap=0, swap_free=0))["rows"].get("Memory.Swap"), None)
check("unused swap is still listed", run(mem=meminfo(swap=8, swap_free=8))["rows"].get("Memory.Swap"), "0 / 8.0 GiB")
check("unreadable filesystem drops Storage", "Storage" in run(filesystem=None)["body"], False)
out = run(cpu_temp=None, stat_before=None, stat_after=None, mem="", filesystem=None)
check("nothing to show", (out.get("tooltip"), out.get("class")), ("<tt>No performance data</tt>", "normal"))

print("VRAM threshold and card choice")
check("2 GiB of video memory shows VRAM", rows(run(cards=[amd(busy=1, used=GIB, total=2 * GIB)]), "GPU.VRAM"), ("1.0 / 2.0 GiB",))
check("below 2 GiB (integrated slice) shows no VRAM",
      rows(run(cards=[amd(busy=1, used=GIB, total=2 * GIB - MIB)]), "GPU.Usage", "GPU.VRAM"), ("1%", None))
small, big = amd(busy=11, used=GIB, total=4 * GIB), amd(busy=22, used=2 * GIB, total=12 * GIB)
for label, cards in (("listed last", [small, big]), ("listed first", [big, small])):
    check(f"the largest dedicated card wins, {label}", rows(run(cards=cards), "GPU.Usage", "GPU.VRAM"), ("22%", "2.0 / 12 GiB"))
check("a connector entry is not a card",
      rows(run(cards=[amd(busy=3)], extra={"sys/class/drm/card0-DP-1/device/gpu_busy_percent": 99,
                                           "sys/class/drm/card0-DP-1/device/mem_info_vram_total": 64 * GIB}), "GPU.Usage"), ("3%",))

print("runtime-suspended card")
asleep = amd(busy=99, temp=95, used=9 * GIB, total=24 * GIB, status="suspended")
other = amd(busy=5, temp=40, used=GIB, total=4 * GIB)
out = run(cards=[asleep, other])
check("another GPU shows instead of the suspended one", (*rows(out, "GPU.Usage", "GPU.Edge", "GPU.VRAM"), out.get("class")),
      ("5%", "40 °C", "1.0 / 4.0 GiB", "normal"))
SENSORS = ("gpu_busy_percent", "mem_info_vram_used", "temp1_input", "residency_ms")
touched = lambda o, card: sorted({r for r in o["reads"] if r.startswith(f"sys/class/drm/{card}/") and r.endswith(SENSORS)})
check("no sensor of the suspended card is read", touched(out, "card0"), [])
check("control: the same log shows the awake card being read", len(touched(out, "card1")) >= 3, True)
out = run(cards=[asleep])
check("only card suspended: no GPU section", "<b>GPU</b>" in out["body"], False)
idle_card = {"device/power/runtime_status": "suspended", "device/tile0/gt0/gtidle/idle_residency_ms": 1000}
check("no idle counter of a suspended card is read", touched(run(cards=[idle_card]), "card0"), [])

print("nvidia-smi")
smi = nvidia_stub(["37, 61, 4096, 12288"])
out = run(path=smi)
check("nvidia-smi figures fill GPU and VRAM", rows(out, "GPU.Usage", "GPU.Edge", "GPU.VRAM"), ("37%", "61 °C", "4.0 / 12 GiB"))
check("control: the fake nvidia-smi is the one run", (smi / "calls").exists(), True)
check("an [N/A] value drops alone", rows(run(path=nvidia_stub(["[N/A], 61, 4096, 12288"])), "GPU.Usage", "GPU.Edge", "GPU.VRAM"), (None, "61 °C", "4.0 / 12 GiB"))
check("a failing nvidia-smi adds nothing", run(path=nvidia_stub(["NVIDIA-SMI has failed"], 9))["names"], ["CPU.Usage", "CPU.Die", "Memory.Usage", "Memory.Swap", "Storage.System"])
check("nvidia card larger than the sysfs one wins", rows(run(cards=[small], path=smi), "GPU.Usage", "GPU.Edge"), ("37%", "61 °C"))
check("sysfs card larger than the nvidia one wins", rows(run(cards=[amd(busy=22, total=24 * GIB)], path=smi), "GPU.Usage"), ("22%",))
smi = nvidia_stub(["37, 61, 4096, 12288"])
nvidia_card = {"device/power/runtime_status": "suspended", "device/vendor": "0x10de"}
out = run(cards=[nvidia_card, other], path=smi)
check("suspended NVIDIA card: nvidia-smi does not wake it", (smi / "calls").exists(), False)
check("suspended NVIDIA card: the other GPU shows", rows(out, "GPU.Usage", "GPU.Edge"), ("5%", "40 °C"))

print("icon level")
for temp, want in ((80, "normal"), (89, "normal"), (90, "hot")):
    check(f"CPU at {temp} °C: icon {want}", run(cpu_temp=temp).get("class"), want)
    check(f"GPU at {temp} °C: icon {want}", run(cards=[amd(temp=temp)]).get("class"), want)
# Arbitrary limits on both sides of the default, so no host value is assumed.
for limit in (72, 99):
    flag = ("--cpu-hot", str(limit))
    for temp, want in ((limit - 1, "normal"), (limit, "hot")):
        check(f"--cpu-hot {limit}: CPU at {temp} °C: icon {want}", run(cpu_temp=temp, args=flag).get("class"), want)
    for temp, want in ((89, "normal"), (90, "hot")):
        check(f"--cpu-hot {limit}: GPU stays on its own limit at {temp} °C",
              run(cpu_temp=None, cards=[amd(temp=temp)], args=flag).get("class"), want)
for used, want in ((9.4, "normal"), (9.5, "hot")):
    check(f"{used} of 10 GiB swap: icon {want}", run(mem=meminfo(swap=10, swap_free=10 - used)).get("class"), want)
for label, kwargs in (("CPU", {"stat_after": stat(1100, 900)}), ("GPU", {"cards": [amd(busy=100)]})):
    check(f"full {label} usage leaves the icon alone", run(**kwargs).get("class"), "normal")
for label, kwargs in (("VRAM", {"cards": [amd(used=8 * GIB, total=8 * GIB)]}),
                      ("RAM", {"mem": meminfo(available=0)}), ("disk", {"filesystem": disk(100, 0, 0)})):
    check(f"full {label} turns the icon red", run(**kwargs).get("class"), "hot")
check("a value that is not in the tooltip leaves the icon alone",
      run(cards=[amd(busy=1, used=GIB, total=GIB)]).get("class"), "normal")
check("a hot non-CPU sensor alone leaves the icon alone", run(cpu_temp=None, extra={
    "sys/class/hwmon/hwmon0/name": "nvme", "sys/class/hwmon/hwmon0/temp1_input": 99000}).get("class"), "normal")
for sensor in ("coretemp", "zenpower", "cpu_thermal"):
    check(f"{sensor} is a CPU sensor", rows(run(cpu_temp=66, sensor=sensor), "CPU.Die"), ("66 °C",))
check("x86_pkg_temp thermal zone is the fallback", rows(run(cpu_temp=None, extra={
    "sys/class/thermal/thermal_zone0/type": "acpitz", "sys/class/thermal/thermal_zone0/temp": 30000,
    "sys/class/thermal/thermal_zone1/type": "x86_pkg_temp", "sys/class/thermal/thermal_zone1/temp": 91000}), "CPU.Die"), ("91 °C",))

print("icon level with the sensor panel")
PCI = "pci0"
PANEL = ("--cpu-limit", "89", "--cpu-sensor", "k10temp/Tctl", "--gpu-pci", PCI)


def panel_card(edge=40, junction=50, crit=(100, 110)):
    card = amd(busy=4, total=16 * GIB)
    for i, (label, temp, limit) in enumerate((("edge", edge, crit[0]), ("junction", junction, crit[1])), 1):
        card[f"device/hwmon/hwmon7/temp{i}_label"] = label
        card[f"device/hwmon/hwmon7/temp{i}_input"] = temp * 1000
        if limit:
            card[f"device/hwmon/hwmon7/temp{i}_crit"] = limit * 1000
    return card


def panel(cpu=50, cards=None, **kwargs):
    return run(cpu_temp=None, args=PANEL, cards=[panel_card()] if cards is None else cards, extra={
        "sys/class/hwmon/hwmon1/name": "k10temp", "sys/class/hwmon/hwmon1/temp1_label": "Tctl",
        "sys/class/hwmon/hwmon1/temp1_input": cpu * 1000}, **kwargs)


for temp, want in ((84, "normal"), (85, "hot")):
    check(f"CPU limit 89: {temp} °C is {want}", panel(cpu=temp).get("class"), want)
for temp, want in ((94, "normal"), (95, "hot")):
    check(f"edge limit 100: {temp} °C is {want}", panel(cards=[panel_card(edge=temp)]).get("class"), want)
for temp, want in ((104, "normal"), (105, "hot")):
    check(f"junction limit 110: {temp} °C is {want}", panel(cards=[panel_card(junction=temp)]).get("class"), want)
check("the card's own temp*_crit applies", panel(cards=[panel_card(edge=76, crit=(80, 110))]).get("class"), "hot")
check("without temp*_crit the panel's fallbacks apply",
      (panel(cards=[panel_card(edge=95, crit=(None, None))]).get("class"),
       panel(cards=[panel_card(junction=104, crit=(None, None))]).get("class")), ("hot", "normal"))
check("the junction that can turn the icon red is shown",
      rows(panel(cards=[panel_card(junction=106)]), "GPU.Usage", "GPU.Edge", "GPU.Junction"), ("4%", "40 °C", "106 °C"))
check("the pinned card wins over a larger one",
      rows(panel(cards=[panel_card(edge=41), amd(busy=99, temp=99, total=64 * GIB)]), "CPU.Die", "GPU.Usage", "GPU.Edge"),
      ("50 °C", "4%", "41 °C"))

print("liquid rows")


def loop(cpu, gpu):
    files = {"sys/class/hwmon/hwmon2/name": "nct6687"}
    for i, (label, value) in enumerate((("SMBus 1", cpu), ("SMBus 0", gpu)), 1):
        if value is not None:
            files[f"sys/class/hwmon/hwmon2/temp{i}_label"] = label
            files[f"sys/class/hwmon/hwmon2/temp{i}_input"] = value
    return files


LIQUID = ("--cpu-liquid", "nct6687/SMBus 1", "--gpu-liquid", "nct6687/SMBus 0")
out = run(cards=[FULL_CARD], args=LIQUID, extra=loop(34500, 41600))
check("a Liquid row in each of the CPU and GPU sections", out["names"][:6],
      ["CPU.Usage", "CPU.Die", "CPU.Liquid", "GPU.Usage", "GPU.Edge", "GPU.Liquid"])
check("their values", rows(out, "CPU.Liquid", "GPU.Liquid"), ("34 °C", "42 °C"))
plain = run(cards=[FULL_CARD]).get("body")
for label, kwargs in (("not configured", {"extra": loop(34000, 41000)}), ("unreadable", {"args": LIQUID})):
    check(f"liquid {label}: tooltip as without the panel", run(cards=[FULL_CARD], **kwargs).get("body"), plain)
check("one unreadable loop drops its row alone",
      run(cards=[FULL_CARD], args=LIQUID, extra=loop(None, 41000))["body"].count("Liquid"), 1)
for milli, want in ((45000, "normal"), (46000, "hot")):
    check(f"coolant at {milli // 1000} °C: icon {want}", run(args=LIQUID, extra=loop(milli, None)).get("class"), want)

print("tooltip colours")
# readable on black as they are, so they come out unshaded
COLOURS = ("--color-ok", "#00ff00", "--color-warn", "#ffaa00", "--color-hot", "#ff6666",
           "--color-busy", "#ff66ff", "--color-bg", "#000000")
NAMES = {"#00ff00": "ok", "#ffaa00": "warn", "#ff6666": "hot", "#ff66ff": "busy"}


def painted(out, *keys):
    return [NAMES.get(c, c) for key in keys for c in out["colours"].get(key, [])]


for temp, want in ((79, "ok"), (80, "warn"), (90, "hot")):
    check(f"CPU {temp} °C is {want}", painted(run(cpu_temp=temp, args=COLOURS), "CPU.Die"), [want])
for temp, want in ((34, "ok"), (35, "warn"), (45, "warn"), (46, "hot")):
    check(f"liquid {temp} °C is {want}",
          painted(run(args=LIQUID + COLOURS, extra=loop(temp * 1000, None)), "CPU.Liquid"), [want])
check("with the panel the CPU temperature uses its limit",
      painted(run(cpu_temp=76, args=("--cpu-limit", "89", *COLOURS)), "CPU.Die"), ["warn"])
for temp, want in ((54, "ok"), (55, "warn"), (69, "warn"), (70, "hot")):
    out = run(args=COLOURS, extra={"sys/class/hwmon/hwmon3/name": "spd5118",
                                   "sys/class/hwmon/hwmon3/temp1_input": temp * 1000})
    check(f"RAM {temp} °C is {want}", (painted(out, "Memory.Temp"), out.get("class")),
          ([want], "hot" if want == "hot" else "normal"))
# temp1_max 82850 rounds to 83: orange from 71, red from 79
for temp, want in ((70, "ok"), (71, "warn"), (78, "warn"), (79, "hot")):
    built = drives()
    (built[0] / "sys/devices/nvme1n1/device/hwmon1/temp1_input").write_text(f"{temp * 1000}\n")
    out = run(built=built, args=configured() + COLOURS, filesystems=BOTH)
    check(f"disk {temp} °C of 83 is {want}", (painted(out, "Storage.Games"), out.get("class")),
          ([want], "hot" if want == "hot" else "normal"))
for share, want in ((84, []), (85, ["warn"]), (95, ["hot"])):
    check(f"disk {share} % share is {want}",
          painted(run(filesystem=disk(100, 100 - share, 100 - share), args=COLOURS), "Storage.System"), want)
for used, want in ((8.4, []), (8.5, ["warn"]), (9.5, ["hot"])):
    check(f"{used} of 10 GiB swap is {want}",
          painted(run(mem=meminfo(swap=10, swap_free=10 - used), args=COLOURS), "Memory.Swap"), want)
out = run(cards=[amd(busy=96, temp=50, used=14 * GIB, total=16 * GIB)], args=COLOURS)
check("full GPU usage is marked, not warned; VRAM by share",
      (painted(out, "GPU.Usage"), painted(out, "GPU.Edge"), painted(out, "GPU.VRAM")), (["busy"], ["ok"], ["warn"]))
for load, want in ((84, []), (85, ["busy"]), (100, ["busy"])):
    out = run(stat_before=stat(0, 0), stat_after=stat(load, 100 - load), args=COLOURS)
    check(f"CPU usage {load} %", painted(out, "CPU.Usage"), want)
check("headers and labels stay plain",
      re.sub(r"<span color='#[0-9a-f]{6}'>[^<]*</span>", "#", out.get("body", "")).split("\n")[:3],
      ["<b>CPU</b>", "  Usage   #", "  Die     #"])

print("Intel load from idle residency")
for label, name in (("xe", "device/tile0/gt0/gtidle/idle_residency_ms"), ("i915", "gt/gt0/rc6_residency_ms")):
    card = {name: 7000}
    for idle, want in ((200, "80%"), (1000, "0%"), (0, "100%"), (1800, "0%")):
        got = run(cards=[card], residency={f"sys/class/drm/card0/{name}": 7000 + idle})
        check(f"{label}: {idle} ms idle of a 1000 ms sample is {want} load", rows(got, "GPU.Usage"), (want,))
check("a reported busy percentage wins over idle residency",
      rows(run(cards=[{**amd(busy=12), "gt/gt0/rc6_residency_ms": 7000}]), "GPU.Usage"), ("12%",))

print("agreement with the sensor panel")
import importlib.util
import io
import types

for name in ("PIL", "pywayland", "pywayland.client", "pywayland.protocol", "pywayland.protocol.drm_lease_v1"):
    stub = sys.modules[name] = types.ModuleType(name)
    stub.Image = stub.ImageDraw = stub.ImageFont = stub.Display = stub.WpDrmLeaseDeviceV1 = None


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


bar = load("performance", SRC)
panel_app = load("sensor_panel", PANEL_SRC)

reading = work / "temp1_input"
mismatched = []
for millidegrees in range(30000, 100001, 125):
    reading.write_text(str(millidegrees))
    sensor = panel_app.Sensor("chip", "label")
    sensor.input = str(reading)
    if sensor.celsius() != bar.celsius(millidegrees):
        mismatched.append(millidegrees)
check("millidegrees round the same", mismatched[:5], [])


def panel_load(before, after):
    meter = panel_app.CpuLoad()
    for text in (before, after):
        panel_app.open = lambda *_a, text=text: io.StringIO(text + "\n")
        total, _ = meter.sample()
    return total


def bar_load(before, after):
    values = [[int(v) for v in text.split()[1:9]] for text in (before, after)]
    return bar.cpu_percent(*((sum(v), v[3] + v[4]) for v in values))


mismatched = [(busy, span) for span in (8, 40, 200, 800, 3200) for busy in range(span + 1)
              if panel_load(stat(0, 1), stat(busy, 1 + span - busy)) != bar_load(stat(0, 1), stat(busy, 1 + span - busy))]
check("CPU usage is the same figure", mismatched[:5], [])
del panel_app.open
check("same sampling window", panel_app.TICK, bar.SAMPLE_SECONDS)

# one scheme for both, with accents that need shading on these light backgrounds
BASE = {f"base0{n}": "808080" for n in "0123456789ABCDEF"}
BASE.update(base00="eff1f5", base01="e6e9ef", base05="4c4f69", base08="f38ba8", base09="fab387", base0B="a6e3a1",
            base0D="89b4fa", base0E="cba6f7")
scheme = work / "scheme.yaml"
scheme.write_text("".join(f'{name}: "#{value}"\n' for name, value in BASE.items()))
theme = panel_app.Theme(str(scheme))
SAME = ("--color-ok", "#a6e3a1", "--color-warn", "#fab387", "--color-hot", "#f38ba8",
        "--color-busy", "#cba6f7", "--color-bg", "#eff1f5")


def shown(out, key):
    return out["colours"].get(key, [])


def hexed(colour):
    return "#%02x%02x%02x" % colour


for load, temp, loop_temp in ((84, 75, 34), (85, 76, 35), (95, 85, 46)):
    out = run(cpu_temp=None, stat_before=stat(0, 0), stat_after=stat(load, 100 - load),
              args=("--cpu-limit", "89", "--cpu-sensor", "k10temp/Tctl", *LIQUID[:2], *SAME), extra={
                  **loop(loop_temp * 1000, None), "sys/class/hwmon/hwmon1/name": "k10temp",
                  "sys/class/hwmon/hwmon1/temp1_label": "Tctl", "sys/class/hwmon/hwmon1/temp1_input": temp * 1000})
    usage = [hexed(theme.status["busy"])] if load >= 85 else []
    check(f"tooltip and panel colour {load} %, {temp} °C and coolant {loop_temp} °C alike",
          (shown(out, "CPU.Usage") + shown(out, "CPU.Die"), shown(out, "CPU.Liquid"), theme.usage(load, theme.text) == theme.status["busy"]),
          (usage + [hexed(theme.die(temp, 89))], [hexed(theme.liquid(loop_temp))], load >= 85))
check("status colours are readable on the shared background",
      [state for state, colour in theme.status.items()
       if panel_app.contrast(colour, bytes.fromhex(BASE["base00"])) < 4.5], [])
def red(temp, limit):
    data = {"cpu": None, "cpu_temp": temp, "mem": {}, "gpu": None}
    return bar.tooltip(data, cpu_limit=limit)[1]


mismatched = [(temp, limit) for limit in range(60, 121) for temp in range(40, 121)
              if red(temp, limit) != (theme.die(temp, limit) == theme.status["hot"])]
check("the icon is red exactly when the panel's die() is", mismatched[:5], [])

print("real run (no patched clock or filesystem)")
root, _ = machine(cpu_temp=None, stat_before=None, stat_after=None, mem="")
proc = subprocess.run([sys.executable, "-I", "-B", SRC], capture_output=True, text=True, timeout=30,
                      env={"PATH": str(NO_NVIDIA), "PERF_ROOT": str(root), "PERF_DISK": str(root / "missing")})
check("an empty fake root prints one JSON line with no data", proc.stdout,
      json.dumps({"text": "normal", "alt": "normal", "class": "normal", "tooltip": "<tt>No performance data</tt>"}) + "\n")
proc = subprocess.run([sys.executable, "-I", "-B", SRC], capture_output=True, text=True, timeout=30,
                      env={"PATH": str(NO_NVIDIA), "PERF_ROOT": str(root), "PERF_DISK": str(root)})
check("PERF_DISK picks the filesystem shown", proc.stdout.count("<b>Storage</b>"), 1)

if failures:
    print(f"\n{len(failures)} of {total} checks failed")
    sys.exit(1)
print(f"\nAll {total} checks passed.")
