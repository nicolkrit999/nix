import json
import os
import re
import subprocess
import sys
import tempfile
from datetime import datetime
from pathlib import Path

snippets = json.loads(Path(sys.argv[1]).read_text())
texts = json.loads(Path(sys.argv[2]).read_text())
bars = {}
for key, text in texts.items():
    if not key.endswith(("/panel", "/calendar")):
        parsed = json.loads(text)
        bars[key] = parsed if isinstance(parsed, list) else [parsed]

work = Path(tempfile.mkdtemp(prefix="wbx-"))
stubs = work / "bin"
stubs.mkdir()
calls = work / "calls"


def check(name, got, want):
    print(f"{name}\t" + ("ok" if got == want else f"FAIL: want {want!r}, got {got!r}"))


def stub(name, body):
    path = stubs / name
    path.write_text(f"#!/usr/bin/env bash\n{body}\n")
    path.chmod(0o755)
    return path


stub("nmcli", r'''case "$*" in
"-t -f DEVICE,TYPE,STATE dev") cat "$NM/devices" ;;
"-t -f active,signal,freq,ssid dev wifi list --rescan no") cat "$NM/list" ;;
"-t -f GENERAL.CONNECTION,CAPABILITIES.SPEED,IP4.ADDRESS,IP4.GATEWAY,IP4.DNS dev show "*) cat "$NM/show-${!#}" ;;
*) echo "unexpected nmcli $*" >&2; exit 64 ;;
esac''')
stub("swaync-client", r'''[[ "$*" == "-swb" ]] || exit 64
cat "$SWAYNC_LINES"''')
stub("bluetoothctl", r'''echo "bluetoothctl $*" >>"$CALLS"
[[ "$*" == "show" ]] && printf 'Controller AA\n\tPowered: %s\n' "$BT_POWERED"
exit 0''')
stub("rfkill", 'echo "rfkill $*" >>"$CALLS"')
stub("sleep", 'echo "sleep $*" >>"$CALLS"')


def isolate(cmd):
    """Point the store-path tools at PATH; refuse to run anything still naming the store."""
    cmd = re.sub(r"/nix/store/[^ ]+/bin/(jq|rfkill)\b", lambda m: str(stubs / "rfkill") if m[1] == "rfkill" else "jq", cmd)
    return None if "/nix/store/" in cmd else cmd


def run(cmd, **env):
    safe = isolate(cmd)
    if safe is None:
        return "not run: unstubbed store path"
    result = subprocess.run(["bash", "--posix", "-c", safe], capture_output=True, text=True, timeout=30,
                            env={**os.environ, "PATH": f"{stubs}:{os.environ['PATH']}", "CALLS": str(calls), **env})
    return result.stdout.strip() if result.returncode == 0 else f"rc={result.returncode} {result.stderr.strip()[-200:]}"


def unique(suffix):
    keys = [k for k in snippets if k.endswith(suffix)]
    return len(keys), sorted({snippets[k] for k in keys})


check("control: a command with another store tool is not run", isolate("/nix/store/abc-x/bin/nmcli dev"), None)

clocks, quiet = [], []
for key, bar_list in bars.items():
    for bar in bar_list:
        clock = bar.get("clock", {})
        clocks.append((clock.get("format", ""), clock.get("format-alt", "")))
        for name in ("custom/wifi", "custom/notification"):
            if name in bar:
                quiet.append((bar[name].get("return-type"), bar[name].get("tooltip", True)))

moment = datetime(2026, 12, 12, 17, 36)


def rendered(fmt):
    found = re.findall(r"\{:([^}]*)\}", fmt)
    return moment.strftime(found[0]) if len(found) == 1 else fmt


check("clock corpus covers every bar", len(clocks) >= 10, True)
check("clock shows date and 12h time by default", sorted({rendered(a) for a, _ in clocks}), ["12 Dec | 05:36 PM"])
check("clock alternative shows the time alone", sorted({rendered(b) for _, b in clocks}), ["05:36 PM"])
check("wifi and notification are json modules with tooltips left on", sorted(set(quiet), key=repr), [("json", True)])
check("no bar or panel command closes all notifications",
      [k for k, t in texts.items() if re.search(r"swaync-client(?: -\w+)*? (?:-C\b|--close-all)", t)], [])

count, execs = unique("/custom/notification.exec")
check("notification exec corpus is one script shared by at least 3 bars", (count >= 3, len(execs)), (True, 1))
IDLE, ON, DND = "\U000f009c", "\U000f009a", "\U000f009b"
SPAN = re.compile(r"^<span color='#[0-9a-fA-F]{6}'>(.)</span>(.*)$")
cases = [("none", 0, IDLE, "", "No notifications", "off"),
         ("notification", 1, ON, " 1", "1 notification", "off"),
         ("inhibited-notification", 3, ON, " 3", "3 notifications", "off"),
         ("dnd-none", 0, DND, "", "No notifications", "on"),
         ("dnd-notification", 2, DND, " 2", "2 notifications", "on"),
         ("dnd-inhibited-notification", 4, DND, " 4", "4 notifications", "on")]
if execs:
    lines = work / "swaync"
    lines.write_text("".join(json.dumps({"text": str(n), "alt": alt, "tooltip": "", "class": ""}) + "\n" for alt, n, *_ in cases))
    out = run(execs[0], SWAYNC_LINES=str(lines)).splitlines()
    try:
        got = [json.loads(line) for line in out]
    except ValueError:
        got = []
    check("notification emits one json object per swaync event", (len(got), out[:1] if not got else []), (len(cases), []))
    for (alt, n, glyph, suffix, summary, state), item in zip(cases, got):
        match = SPAN.match(item.get("text", ""))
        shown = (match[1], match[2]) if match else (item.get("text", "")[:1], item.get("text", "")[1:])
        check(f"notification {alt} {n}: icon and count", (bool(match), *shown), (glyph != IDLE, glyph, suffix))
        flip = "off" if state == "on" else "on"
        check(f"notification {alt} {n}: tooltip", item.get("tooltip"),
              f"{summary}\nDo not disturb: {state}\nRight click to turn it {flip}")

count, execs = unique("/custom/wifi.exec")
check("wifi exec corpus is one script shared by at least 3 bars", (count >= 3, len(execs)), (True, 1))
WIFI, WIRED, OFF = "\U000f0928", "\U000f0200", "\U000f092d"


def wifi(devices="", networks="", **show):
    root = Path(tempfile.mkdtemp(dir=work))
    (root / "devices").write_text(devices)
    (root / "list").write_text(networks)
    for dev, body in show.items():
        (root / f"show-{dev}").write_text(body)
    out = run(execs[0], NM=str(root))
    try:
        data = json.loads(out)
    except ValueError:
        return out, "", ""
    match = SPAN.match(data.get("text", ""))
    return (match[1], match[2].strip(), data.get("tooltip")) if match else (data.get("text"), "", data.get("tooltip"))


HINT = "Click to edit connections"
DOCKER = "docker0:ethernet:connected (externally)\n"
ETH = ("GENERAL.CONNECTION:Wired 1\nCAPABILITIES.SPEED:1000 Mb/s\nIP4.ADDRESS[1]:192.0.2.2/24\n"
       "IP4.GATEWAY:192.0.2.1\nIP4.DNS[1]:192.0.2.53\nIP4.DNS[2]:192.0.2.54\n")
BARE = "GENERAL.CONNECTION:Wired 1\nCAPABILITIES.SPEED:unknown\nIP4.GATEWAY:\nIP4.DNS[1]:--\n"
# nmcli -t escapes ':' and '\' in lists (the ssid) but not in `dev show` (the connection name)
WLAN = "IP4.ADDRESS[1]:192.0.2.9/24\nIP4.GATEWAY:192.0.2.1\nIP4.DNS[1]:192.0.2.53\n"
WLAN_TIP = f"wlan9 · signal 70% · 5180 MHz\nIP 192.0.2.9/24\nGateway 192.0.2.1\nDNS 192.0.2.53\n{HINT}"
NETWORKS = "no:12:2412 MHz:Other\nyes:70:5180 MHz:A&B\\:5\\\\G\n"
if execs:
    icon, label, tip = wifi(f"{DOCKER}wlan9:wifi:connected\neth9:ethernet:connected\n",
                            NETWORKS, wlan9="GENERAL.CONNECTION:A&B:5\\G\n" + WLAN, eth9=ETH)
    check("wifi wins over ethernet, bar text is the icon alone", (icon, label), (WIFI, ""))
    check("wifi tooltip: connection, device, signal and frequency, addresses", tip, f"A&amp;B:5\\G\n{WLAN_TIP}")
    _, _, tip = wifi("wlan9:wifi:connected\n", NETWORKS, wlan9="GENERAL.CONNECTION:Home\n" + WLAN)
    check("wifi tooltip names the network when the connection was renamed", tip,
          f"Network A&amp;B:5\\G\nHome\n{WLAN_TIP}")
    icon, label, tip = wifi(f"{DOCKER}eth9:ethernet:connected\n", eth9=ETH)
    check("ethernet: icon alone, skipping docker's externally connected link", (icon, label), (WIRED, ""))
    check("ethernet tooltip: speed, address, gateway, joined DNS", tip,
          f"Wired 1\neth9 · 1000 Mb/s\nIP 192.0.2.2/24\nGateway 192.0.2.1\nDNS 192.0.2.53, 192.0.2.54\n{HINT}")
    icon, label, tip = wifi("eth9:ethernet:connected\n", eth9=BARE)
    check("ethernet tooltip drops unknown speed and empty rows", tip, f"Wired 1\neth9\n{HINT}")
    icon, label, tip = wifi(f"{DOCKER}eth9:ethernet:unavailable\n", "no:12:2412 MHz:Other\n")
    check("only an externally connected link is offline, icon alone", (icon, label, tip),
          (OFF, "", f"Not connected. {HINT}"))

toggles = sorted({v for k, v in snippets.items() if k.endswith("/panel.bluetoothToggle")})
check("bluetoothToggle is one command on all bars", len(toggles), 1)
for powered, want in (("yes", ["bluetoothctl show", "bluetoothctl power off"]),
                      ("no", ["bluetoothctl show", "rfkill unblock bluetooth", "sleep 1", "bluetoothctl power on"])):
    calls.write_text("")
    out = run(toggles[0], BT_POWERED=powered) if toggles else "no command"
    check(f"bluetoothToggle with Powered {powered}: calls in order", (out, calls.read_text().splitlines()), ("", want))

# Clicks that open nothing: the panels close and the action still happens in the same click.
for name, body in (("waybar-panel", 'echo "waybar-panel $*" >>"$CALLS"; exit "${WP_RC:-0}"'),
                   ("coffee-toggle", 'echo coffee-toggle >>"$CALLS"'),
                   ("wpctl", 'echo "wpctl $*" >>"$CALLS"'),
                   ("mmsg", 'echo "mmsg $*" >>"$CALLS"\n[[ "$1" == get ]] && printf \'{"monitors":[{"active":true,"layout_symbol":"%s"}]}\\n\' "$MM_LAYOUT"\nexit 0'),
                   ("swaync-client", 'echo "swaync-client $*" >>"$CALLS"')):
    stub(name, body)


def clicked(suffix, **env):
    found = unique(suffix)[1]
    if len(found) != 1:
        return f"{len(found)} distinct commands"
    calls.write_text("")
    out = run(re.sub(r"/nix/store/[^ ]+/bin/(waybar-panel|coffee-toggle|wpctl)\b", r"\1", found[0]), **env)
    return out, calls.read_text().splitlines()


for label, suffix, env, want in (
        ("coffee click", "/custom/coffee.on-click", {}, ["waybar-panel close", "coffee-toggle"]),
        ("volume right click", "/pulseaudio.on-click-right", {},
         ["waybar-panel close", "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"]),
        ("notification right click", "/custom/notification.on-click-right", {},
         ["waybar-panel close notifications", "swaync-client -d -sw"]),
        ("layout click on scroller", "/custom/layout.on-click", {"MM_LAYOUT": "S"},
         ["waybar-panel close", "mmsg get all-monitors", "mmsg dispatch setlayout,tile"]),
        ("layout click on tile", "/custom/layout.on-click", {"MM_LAYOUT": "T"},
         ["waybar-panel close", "mmsg get all-monitors", "mmsg dispatch setlayout,scroller"]),
        ("layout right click", "/custom/layout.on-click-right", {},
         ["waybar-panel close", "mmsg dispatch setlayout,scroller"])):
    check(f"{label}: closes the panels, then acts", clicked(suffix, **env), ("", want))
check("a failing close does not swallow the click", clicked("/custom/coffee.on-click", WP_RC="1"),
      ("", ["waybar-panel close", "coffee-toggle"]))
