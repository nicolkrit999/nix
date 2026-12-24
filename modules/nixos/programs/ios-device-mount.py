"""Mount USB-connected iPhones/iPads under /run/media/<user>/<device>/.

Layout: <device>/Media (AFC media partition), <device>/Apps/<app> (Documents of
file-sharing apps). Runs as root; ifuse runs as <user>. Device and app names are
untrusted input. Root never looks inside a mountpoint.
"""
import argparse
import html
import json
import os
import plistlib
import pwd
import re
import signal
import subprocess
import sys
import time
import unicodedata
from pathlib import Path

POLL = 3
MOUNT_TIMEOUT = 20
STATE = Path("/run/ios-device-mount/dirs.json")
USBMUXD_SOCKET = "/var/run/usbmuxd"
UDID = re.compile(r"[0-9A-Fa-f][0-9A-Fa-f-]{19,63}")
APPID = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")


def log(msg):
    print(msg, file=sys.stderr, flush=True)


def run(cmd, timeout=30, **kw):
    try:
        return subprocess.run(cmd, capture_output=True, timeout=timeout, **kw)
    except subprocess.TimeoutExpired:
        log("timeout: %s" % cmd[0])
        return subprocess.CompletedProcess(cmd, 124, b"", b"")


def text(result):
    return (result.stdout + result.stderr).decode("utf-8", "replace")


def safe_name(raw, fallback):
    s = unicodedata.normalize("NFC", raw).replace("/", "-").replace("\\", "-")
    s = "".join(c for c in s if unicodedata.category(c)[0] != "C")
    s = s.strip().lstrip(".").strip()
    s = s.encode("utf-8")[:80].decode("utf-8", "ignore").strip()
    return s or fallback


def mountpoints():
    with open("/proc/self/mountinfo", encoding="utf-8", errors="surrogateescape") as f:
        return {
            re.sub(r"\\([0-7]{3})", lambda m: chr(int(m.group(1), 8)), line.split()[4])
            for line in f
        }


def normalize(serial):
    return serial.replace("-", "").lower()


def usb_devices():
    """serial -> signature that changes on replug, re-enumeration or usbmuxd restart."""
    try:
        st = os.stat(USBMUXD_SOCKET)
        mux = (st.st_ino, st.st_ctime_ns)
    except OSError:
        mux = None
    found = {}
    for dev in Path("/sys/bus/usb/devices").iterdir():
        try:
            if (dev / "idVendor").read_text().strip() != "05ac":
                continue
            if not (dev / "idProduct").read_text().startswith(("12", "19")):
                continue
            serial = (dev / "serial").read_text().strip(" \n\0")
            found[normalize(serial)] = (
                (dev / "devnum").read_text().strip(),
                (dev / "bConfigurationValue").read_text().strip(),
                mux,
            )
        except OSError:
            continue
    return found


class Mounter:
    def __init__(self, user, app_documents):
        self.pw = pwd.getpwnam(user)
        self.app_documents = app_documents
        self.base = Path("/run/media") / user
        self.as_user = {
            "user": self.pw.pw_uid,
            "group": self.pw.pw_gid,
            "extra_groups": os.getgrouplist(user, self.pw.pw_gid),
            "env": {"PATH": "/run/wrappers/bin:" + os.environ.get("PATH", "")},
        }
        self.devices = {}
        self.settling = {}

    # --- notifications

    def notify(self, dev, msg):
        if msg in dev["notified"]:
            return
        dev["notified"].add(msg)
        log(msg)
        bus = "/run/user/%d/bus" % self.pw.pw_uid
        if not os.path.exists(bus):
            return
        opts = dict(self.as_user)
        opts["env"] = dict(opts["env"], DBUS_SESSION_BUS_ADDRESS="unix:path=" + bus)
        run(["notify-send", "-a", "ios-device", "iPhone/iPad", html.escape(msg)], timeout=10, **opts)

    # --- directories

    def ensure_base(self):
        self.base.parent.mkdir(mode=0o755, exist_ok=True)
        try:
            self.base.mkdir(mode=0o700)
        except FileExistsError:
            return
        # Same ownership and ACL udisks2 gives this directory when it creates it.
        run(["setfacl", "-m", "u:%s:rx" % self.pw.pw_name, str(self.base)])

    def save_state(self):
        STATE.write_text(json.dumps([str(d["dir"]) for d in self.devices.values() if d["dir"]]))

    def new_dir(self, parent, name, mode=0o755):
        for i in range(1, 100):
            path = parent / (name if i == 1 else "%s %d" % (name, i))
            try:
                path.mkdir(mode=mode)
            except FileExistsError:
                continue
            os.chmod(path, mode)
            return path
        raise OSError("no free directory name for %r" % name)

    def rmdir(self, path):
        try:
            path.rmdir()
        except FileNotFoundError:
            pass
        except OSError as e:
            log("left %s: %s" % (path, e.strerror))

    def unmount(self, path):
        if str(path) in mountpoints():
            run(["/run/wrappers/bin/fusermount3", "-u", "-z", str(path)], **self.as_user)
        if str(path) in mountpoints():
            run(["umount", "-l", str(path)])

    def remove_tree(self, devdir):
        apps = devdir / "Apps"
        leaves = [devdir / "Media"]
        if apps.is_dir():
            leaves += [apps / n for n in os.listdir(apps)]
        for leaf in leaves:
            self.unmount(leaf)
            self.rmdir(leaf)
        self.rmdir(apps)
        self.rmdir(devdir)

    # --- mounting

    def ifuse(self, udid, leaf, extra):
        """Mount on a new user-owned leaf; return the foreground ifuse process or None."""
        os.chown(leaf, self.pw.pw_uid, self.pw.pw_gid)
        proc = subprocess.Popen(["ifuse", str(leaf), "-f", "-u", udid] + extra, **self.as_user)
        deadline = time.monotonic() + MOUNT_TIMEOUT
        while time.monotonic() < deadline and proc.poll() is None:
            if str(leaf) in mountpoints():
                return proc
            time.sleep(0.2)
        self.stop(proc, leaf)
        return None

    def stop(self, proc, leaf):
        self.unmount(leaf)
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
        self.rmdir(leaf)

    def paired(self, udid, dev):
        if run(["idevicepair", "-u", udid, "validate"]).returncode == 0:
            return True
        result = run(["idevicepair", "-u", udid, "pair"])
        if result.returncode == 0:
            return True
        out = text(result).lower()
        if "denied" in out:
            dev["denied"] = True
            self.notify(dev, "Trust was denied on the device; reconnect it to try again.")
        elif "trust dialog" in out:
            self.notify(dev, "Unlock the device and tap Trust.")
        elif "passcode" in out:
            self.notify(dev, "Unlock the device to mount it.")
        else:
            log("pairing %s failed: %s" % (udid, out.strip()))
        return False

    def mount(self, udid, dev):
        dev["retry"] = time.monotonic() + 5
        if dev["denied"] or not self.paired(udid, dev):
            return
        info = run(["ideviceinfo", "-u", udid, "-k", "DeviceName"])
        raw = info.stdout.decode("utf-8", "replace") if info.returncode == 0 else ""
        if dev["dir"]:
            self.remove_tree(dev["dir"])
        self.ensure_base()
        devdir = self.new_dir(self.base, safe_name(raw, "iOS-" + udid[:8]))
        dev["dir"] = devdir
        self.save_state()
        leaf = self.new_dir(devdir, "Media", 0o700)
        proc = self.ifuse(udid, leaf, [])
        if proc is None:
            self.rmdir(devdir)
            dev["dir"] = None
            dev["retry"] = time.monotonic() + 10
            self.notify(dev, "Could not mount the device; unlock it.")
            return
        dev["mounts"].append((leaf, proc))
        if self.app_documents:
            self.mount_apps(udid, dev)
        self.notify(dev, "Mounted at %s" % devdir)

    def mount_apps(self, udid, dev):
        cmd = ["ideviceinstaller", "-u", udid, "list", "--all", "--xml"]
        for attr in ("CFBundleIdentifier", "CFBundleDisplayName", "UIFileSharingEnabled"):
            cmd += ["-a", attr]
        result = run(cmd, timeout=60)
        try:
            apps = plistlib.loads(result.stdout)
            shared = [a for a in apps if a.get("UIFileSharingEnabled") is True]
        except Exception as e:  # malformed device data must not stop the daemon
            log("app list of %s unreadable: %s" % (udid, e))
            return
        if not shared:
            return
        appsdir = self.new_dir(dev["dir"], "Apps")
        for app in shared:
            appid = str(app.get("CFBundleIdentifier", ""))
            if not APPID.fullmatch(appid):
                continue
            name = safe_name(str(app.get("CFBundleDisplayName", "")), appid)
            leaf = self.new_dir(appsdir, name, 0o700)
            proc = self.ifuse(udid, leaf, ["--documents", appid])
            if proc is not None:
                dev["mounts"].append((leaf, proc))

    def teardown(self, udid):
        dev = self.devices.pop(udid)
        for leaf, proc in dev["mounts"]:
            self.stop(proc, leaf)
        if dev["dir"]:
            self.remove_tree(dev["dir"])
        self.save_state()

    def check_children(self, udid):
        dev = self.devices[udid]
        for leaf, proc in list(dev["mounts"]):
            code = proc.poll()
            if code is None:
                continue
            if code != 0:
                self.teardown(udid)
                return
            # Unmounted by the user: respect it until replug.
            dev["mounts"].remove((leaf, proc))
            self.rmdir(leaf)
            dev["ejected"] = True

    # --- main loop

    def step(self):
        present = usb_devices()
        for udid in list(self.devices):
            if present.get(normalize(udid)) != self.devices[udid]["sig"]:
                self.teardown(udid)
            else:
                self.check_children(udid)
        if not present:
            self.settling = {}
            return
        listed = run(["idevice_id", "-l"]).stdout.decode("ascii", "replace").split()
        settling = {}
        for udid in listed:
            sig = present.get(normalize(udid))
            if sig is None or not UDID.fullmatch(udid):
                continue
            settling[udid] = sig
            if udid not in self.devices:
                if self.settling.get(udid) != sig:
                    continue
                self.devices[udid] = {
                    "sig": sig, "dir": None, "mounts": [], "notified": set(),
                    "denied": False, "ejected": False, "retry": 0,
                }
            dev = self.devices[udid]
            if not dev["mounts"] and not dev["ejected"] and time.monotonic() >= dev["retry"]:
                self.mount(udid, dev)
        self.settling = settling

    def cleanup_stale(self):
        try:
            stale = json.loads(STATE.read_text())
        except (OSError, ValueError):
            return
        for path in map(Path, stale):
            if path.parent.parent == Path("/run/media") and path.is_dir():
                self.remove_tree(path)
        STATE.unlink(missing_ok=True)

    def main(self):
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
        self.cleanup_stale()
        try:
            while True:
                try:
                    self.step()
                except OSError as e:
                    log("error: %s" % e)
                time.sleep(POLL)
        finally:
            signal.signal(signal.SIGTERM, signal.SIG_IGN)
            for udid in list(self.devices):
                self.teardown(udid)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--user", required=True)
    parser.add_argument("--app-documents", action="store_true")
    args = parser.parse_args()
    Mounter(args.user, args.app_documents).main()
