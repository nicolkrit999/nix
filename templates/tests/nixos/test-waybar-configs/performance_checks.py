import json
import subprocess
import sys
import tempfile
from pathlib import Path

SRC = sys.argv[1]
GIB, MIB = 1024**3, 1024**2
KIB_PER_GIB = 1024**2

# The fake clock makes the 0.5 s sample instant and exact; "after" is what the counters read once it elapsed.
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
    if plan["disk"] is None or str(path) != os.environ["PERF_DISK"]:
        raise OSError("no such filesystem")
    return types.SimpleNamespace(**plan["disk"])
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


def run(built=None, path=NO_NVIDIA, filesystem=DISK, residency=None, args=(), **kwargs):
    root, after = built or machine(**kwargs)
    after = {**after, **{str(root / k): f"{v}\n" for k, v in (residency or {}).items()}}
    spec = root / "plan.json"
    reads = root / "reads"
    spec.write_text(json.dumps({"after": after, "disk": filesystem, "reads": str(reads)}))
    proc = subprocess.run(
        [sys.executable, "-I", "-B", "-c", HARNESS, SRC, str(spec), *args], capture_output=True, text=True, timeout=30,
        env={"PATH": str(path), "PERF_ROOT": str(root), "PERF_DISK": str(root / "disk")},
    )
    try:
        out = json.loads(proc.stdout)
    except ValueError:
        return {"class": f"rc={proc.returncode} {proc.stderr.strip()[-300:]}", "rows": {}, "names": [], "reads": []}
    body = out["tooltip"].removeprefix("<tt>").removesuffix("</tt>")
    pairs = [(line.split(" ", 1)[0], line.split(" ", 1)[-1].strip()) for line in body.split("\n")]
    return {**out, "body": body, "rows": dict(pairs), "names": [n for n, _ in pairs],
            "reads": [r.removeprefix(f"{root}/") for r in reads.read_text().splitlines()]}


def rows(out, *names):
    return tuple(out["rows"].get(n) for n in names)


FULL_CARD = amd(busy=42, temp=61, used=4 * GIB, total=16 * GIB)

print("full machine")
out = run(cards=[FULL_CARD])
check("rows in order CPU, GPU, VRAM, RAM, Swap, Disk", out["names"], ["CPU", "GPU", "VRAM", "RAM", "Swap", "Disk"])
check("row values", out.get("body"),
      "CPU    25% / 50 °C\nGPU    42% / 61 °C\nVRAM   4.0 / 16 GiB\nRAM    16 / 64 GiB\nSwap   2.0 / 8.0 GiB\nDisk   25 / 100 GiB / 27% used")
check("text, alt and class carry the level", (out.get("text"), out.get("alt"), out.get("class")), ("normal",) * 3)
check("tooltip is monospaced", (out.get("tooltip", "")[:4], out.get("tooltip", "")[-5:]), ("<tt>", "</tt>"))
check("sizes from 1024 GiB on are shown in TiB", run(filesystem=disk(2048, 1024, 1024))["rows"].get("Disk"), "1.0 / 2.0 TiB / 50% used")
for used, want in ((9.94, "9.9"), (9.96, "10"), (10, "10")):
    check(f"{used} GiB used is shown as {want}",
          run(mem=meminfo(swap=64, swap_free=64 - used))["rows"].get("Swap"), f"{want} / 64 GiB")
check("a total just under 10 GiB is shown as 10", run(mem=meminfo(swap=9.96, swap_free=9.96))["rows"].get("Swap"), "0 / 10 GiB")

print("independent values")
check("CPU without a sensor keeps the load alone", rows(run(cpu_temp=None), "CPU"), ("25%",))
check("CPU without /proc/stat keeps the temperature alone", rows(run(stat_before=None, stat_after=None), "CPU"), ("50 °C",))
gone = run(cpu_temp=None, stat_before=None, stat_after=None)
check("CPU row with nothing vanishes", gone["names"], ["RAM", "Swap", "Disk"])
check("GPU without a load keeps the temperature alone", rows(run(cards=[amd(temp=55)]), "GPU", "VRAM"), ("55 °C", None))
check("GPU without a temperature keeps the load alone", rows(run(cards=[amd(busy=7)]), "GPU"), ("7%",))
out = run(cards=[amd(used=GIB, total=8 * GIB)])
check("GPU row with nothing vanishes, VRAM stays", (out["names"], out["rows"].get("VRAM")),
      (["CPU", "VRAM", "RAM", "Swap", "Disk"], "1.0 / 8.0 GiB"))
check("RAM without MemAvailable vanishes alone", run(mem=meminfo(available=None))["names"], ["CPU", "Swap", "Disk"])
check("Swap without SwapFree vanishes alone", run(mem=meminfo(swap_free=None))["names"], ["CPU", "RAM", "Disk"])
check("no swap line without swap", run(mem=meminfo(swap=0, swap_free=0))["names"], ["CPU", "RAM", "Disk"])
check("unused swap is still listed", run(mem=meminfo(swap=8, swap_free=8))["rows"].get("Swap"), "0 / 8.0 GiB")
check("unreadable filesystem drops the Disk row", run(filesystem=None)["names"], ["CPU", "RAM", "Swap"])
out = run(cpu_temp=None, stat_before=None, stat_after=None, mem="", filesystem=None)
check("nothing to show", (out.get("tooltip"), out.get("class")), ("<tt>No performance data</tt>", "normal"))

print("VRAM threshold and card choice")
check("2 GiB of video memory shows VRAM", rows(run(cards=[amd(busy=1, used=GIB, total=2 * GIB)]), "VRAM"), ("1.0 / 2.0 GiB",))
check("below 2 GiB (integrated slice) shows no VRAM",
      rows(run(cards=[amd(busy=1, used=GIB, total=2 * GIB - MIB)]), "GPU", "VRAM"), ("1%", None))
small, big = amd(busy=11, used=GIB, total=4 * GIB), amd(busy=22, used=2 * GIB, total=12 * GIB)
for label, cards in (("listed last", [small, big]), ("listed first", [big, small])):
    check(f"the largest dedicated card wins, {label}", rows(run(cards=cards), "GPU", "VRAM"), ("22%", "2.0 / 12 GiB"))
check("a connector entry is not a card",
      rows(run(cards=[amd(busy=3)], extra={"sys/class/drm/card0-DP-1/device/gpu_busy_percent": 99,
                                           "sys/class/drm/card0-DP-1/device/mem_info_vram_total": 64 * GIB}), "GPU"), ("3%",))

print("runtime-suspended card")
asleep = amd(busy=99, temp=95, used=9 * GIB, total=24 * GIB, status="suspended")
other = amd(busy=5, temp=40, used=GIB, total=4 * GIB)
out = run(cards=[asleep, other])
check("another GPU shows instead of the suspended one", (*rows(out, "GPU", "VRAM"), out.get("class")),
      ("5% / 40 °C", "1.0 / 4.0 GiB", "normal"))
SENSORS = ("gpu_busy_percent", "mem_info_vram_used", "temp1_input", "residency_ms")
touched = lambda o, card: sorted({r for r in o["reads"] if r.startswith(f"sys/class/drm/{card}/") and r.endswith(SENSORS)})
check("no sensor of the suspended card is read", touched(out, "card0"), [])
check("control: the same log shows the awake card being read", len(touched(out, "card1")) >= 3, True)
out = run(cards=[asleep])
check("only card suspended: no GPU and no VRAM row", out["names"], ["CPU", "RAM", "Swap", "Disk"])
idle_card = {"device/power/runtime_status": "suspended", "device/tile0/gt0/gtidle/idle_residency_ms": 1000}
check("no idle counter of a suspended card is read", touched(run(cards=[idle_card]), "card0"), [])

print("nvidia-smi")
smi = nvidia_stub(["37, 61, 4096, 12288"])
out = run(path=smi)
check("nvidia-smi figures fill GPU and VRAM", rows(out, "GPU", "VRAM"), ("37% / 61 °C", "4.0 / 12 GiB"))
check("control: the fake nvidia-smi is the one run", (smi / "calls").exists(), True)
check("an [N/A] value drops alone", rows(run(path=nvidia_stub(["[N/A], 61, 4096, 12288"])), "GPU", "VRAM"), ("61 °C", "4.0 / 12 GiB"))
check("a failing nvidia-smi adds nothing", run(path=nvidia_stub(["NVIDIA-SMI has failed"], 9))["names"], ["CPU", "RAM", "Swap", "Disk"])
check("nvidia card larger than the sysfs one wins", rows(run(cards=[small], path=smi), "GPU"), ("37% / 61 °C",))
check("sysfs card larger than the nvidia one wins", rows(run(cards=[amd(busy=22, total=24 * GIB)], path=smi), "GPU"), ("22%",))
smi = nvidia_stub(["37, 61, 4096, 12288"])
nvidia_card = {"device/power/runtime_status": "suspended", "device/vendor": "0x10de"}
out = run(cards=[nvidia_card, other], path=smi)
check("suspended NVIDIA card: nvidia-smi does not wake it", (smi / "calls").exists(), False)
check("suspended NVIDIA card: the other GPU shows", rows(out, "GPU"), ("5% / 40 °C",))

print("icon level")
for temp, want in ((79, "normal"), (80, "warm"), (89, "warm"), (90, "hot")):
    check(f"CPU at {temp} °C is {want}", run(cpu_temp=temp).get("class"), want)
    check(f"GPU at {temp} °C is {want}", run(cards=[amd(temp=temp)]).get("class"), want)
# Arbitrary limits on both sides of the default, so no host value is assumed.
for limit in (72, 99):
    flag = ("--cpu-hot", str(limit))
    for temp, want in ((limit - 11, "normal"), (limit - 10, "warm"), (limit - 1, "warm"), (limit, "hot")):
        check(f"--cpu-hot {limit}: CPU at {temp} °C is {want}", run(cpu_temp=temp, args=flag).get("class"), want)
    for temp, want in ((79, "normal"), (80, "warm"), (89, "warm"), (90, "hot")):
        check(f"--cpu-hot {limit}: GPU at {temp} °C stays {want}",
              run(cpu_temp=None, cards=[amd(temp=temp)], args=flag).get("class"), want)
check("a hot GPU wins over a warm CPU", run(cpu_temp=85, cards=[amd(temp=90)], args=("--cpu-hot", "90")).get("class"), "hot")
out = run(cpu_temp=50, mem=meminfo(available=0, swap_free=0), filesystem=disk(100, 0, 0), stat_after=stat(1100, 900),
          cards=[amd(busy=100, temp=50, used=8 * GIB, total=8 * GIB)])
check("full CPU, GPU, memory and disk leave the icon alone", out.get("class"), "normal")
check("a hot non-CPU sensor alone leaves the icon alone", run(cpu_temp=None, extra={
    "sys/class/hwmon/hwmon0/name": "nvme", "sys/class/hwmon/hwmon0/temp1_input": 99000}).get("class"), "normal")
for sensor in ("coretemp", "zenpower", "cpu_thermal"):
    check(f"{sensor} is a CPU sensor", rows(run(cpu_temp=66, sensor=sensor), "CPU"), ("25% / 66 °C",))
check("x86_pkg_temp thermal zone is the fallback", rows(run(cpu_temp=None, extra={
    "sys/class/thermal/thermal_zone0/type": "acpitz", "sys/class/thermal/thermal_zone0/temp": 30000,
    "sys/class/thermal/thermal_zone1/type": "x86_pkg_temp", "sys/class/thermal/thermal_zone1/temp": 91000}), "CPU"), ("25% / 91 °C",))

print("Intel load from idle residency")
for label, name in (("xe", "device/tile0/gt0/gtidle/idle_residency_ms"), ("i915", "gt/gt0/rc6_residency_ms")):
    card = {name: 7000}
    for idle, want in ((100, "80%"), (500, "0%"), (0, "100%"), (900, "0%")):
        got = run(cards=[card], residency={f"sys/class/drm/card0/{name}": 7000 + idle})
        check(f"{label}: {idle} ms idle of a 500 ms sample is {want} load", rows(got, "GPU"), (want,))
check("a reported busy percentage wins over idle residency",
      rows(run(cards=[{**amd(busy=12), "gt/gt0/rc6_residency_ms": 7000}]), "GPU"), ("12%",))

print("real run (no patched clock or filesystem)")
root, _ = machine(cpu_temp=None, stat_before=None, stat_after=None, mem="")
proc = subprocess.run([sys.executable, "-I", "-B", SRC], capture_output=True, text=True, timeout=30,
                      env={"PATH": str(NO_NVIDIA), "PERF_ROOT": str(root), "PERF_DISK": str(root / "missing")})
check("an empty fake root prints one JSON line with no data", proc.stdout,
      json.dumps({"text": "normal", "alt": "normal", "class": "normal", "tooltip": "<tt>No performance data</tt>"}) + "\n")
proc = subprocess.run([sys.executable, "-I", "-B", SRC], capture_output=True, text=True, timeout=30,
                      env={"PATH": str(NO_NVIDIA), "PERF_ROOT": str(root), "PERF_DISK": str(root)})
check("PERF_DISK picks the filesystem shown", proc.stdout.count("<tt>Disk   "), 1)

if failures:
    print(f"\n{len(failures)} of {total} checks failed")
    sys.exit(1)
print(f"\nAll {total} checks passed.")
