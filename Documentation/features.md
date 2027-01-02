# Features

## Adaptive Host Support

Leverage `denix` to create customized environments per host. Each host can choose which modules to enable and configure their behavior using `constants` - typed variables passed to module logic.

### Host-specific home-manager modules
the `/modules` folder contains system-wide general modules, useful for everyone.

The `/users` folder holds modules separate from system-wide ones, enabling highly opinionated, user/host-specific configurations.

The `/templates` folder holds modules not auto-discovered by denix (files without the delib header, or that must be imported manually).

---

## Hybrid Declarative + Non-Declarative Modules

Some tools are better configured through their own official methods rather than Nix syntax. In these cases a `.nix` file applies basic logic and/or sources an external directory, while the rest of the config lives in its original location.

This enables two scenarios:
1. **With a custom setup** (e.g. stowed from another repo or by using `mkOutOfStoreSymlink`): the `.nix` config and the original file merge - hybrid environment.
2. **Without a custom setup**: only the `.nix` behavior applies; the rest is default.

Currently applies to:
- **Caelestia**: `caelestia-main.nix` ↔ `~/.config/caelestia/shell.json`
- **Noctalia**: `noctalia-main.nix` writes `~/.config/noctalia/config.toml`; GUI changes go to `~/.local/state/noctalia/settings.toml`, which overrides it

---

## Theming

A base16 colorscheme is chosen per host. The user can also enable Catppuccin (which support choosing the accent color) via the official [catppuccin-nix](https://nix.catppuccin.com/) module.

- View available flavors and accents at the [Catppuccin palette](https://catppuccin.com/palette/).
- When Catppuccin is enabled the matching stylix target is disabled to avoid conflicts:

  ```nix
  alacritty.enable = !catppuccin;
  ```

---

### Host font

Each host can pick one Nerd Font (`myFont` in its `default.nix`, a nixpkgs `nerd-fonts` attribute such as `"fira-code"`). Terminals, bars, notifications, the lock screen, launchers, the sensor panel, the stylix fonts and the specialisations follow it, on NixOS, macOS and standalone home. Unset, it is JetBrainsMono. The SDDM themes keep their own fonts. Accepted forms and warnings: [possibilities.md](./usage/denix/possibilities.md) (`constants.font`).

---

## Wallpapers (video and gif included in window managers)

Wallpapers are host-specific and tied to the monitor list. They apply automatically in all desktop environments and windows managers (on COSMIC they are written declaratively through cosmic-manager, static images only).

- First monitor → first wallpaper, second monitor → second wallpaper, etc
- An entry targeted at `*` is a fallback: it applies only to outputs without their own entry, including monitors hot-plugged later that the host file does not declare. It never stacks under a declared monitor, and mirrored or disabled outputs get no wallpaper.
- On Hyprland, niri, MangoWM and driftwm one supervisor (`<wm>-wallpaperd`) owns all wallpaper processes: it reconciles on output changes, retries failed starts, restarts a crashed `mpvpaper`, and reconnects if the compositor event stream drops without killing running wallpapers. A second instance exits immediately (lock).
- The supervisor is not a denix module and has no enable toggle. It lives in `modules/nixos/programs/de-wm/wallpaperd/` (`mk-wallpaperd.nix` turns the `wallpapers` list into per-output `OUTPUT=video|image:/nix/store/...` arguments and packages `wallpaperd.sh` with only the tools it needs). That folder is excluded from denix auto-discovery in `flake.nix`; `hyprland-main.nix`, `niri-main.nix`, `mango-main.nix` and `driftwm-main.nix` import it directly, so it runs whenever one of those WMs is enabled. It starts nothing when `skwdWall` is enabled, when a shell owns the wallpaper (caelestia/noctalia on Hyprland, noctalia on niri/MangoWM), or when the `wallpapers` list is empty.
- In KDE Plasma the wallpapers are written by plasma-manager (`programs.plasma.workspace.wallpaper`) and the "primary" monitor takes the first wallpaper - if you change the primary monitor in System Settings, it will get the first wallpaper. On hosts without catppuccin the stylix KDE target owns the colours only (`useWallpaper = false`), so it never re-applies its own wallpaper over these.
- GNOME always uses one static image (the primary wallpaper entry, or the fallback wallpaper when that entry has no `wallpaperURL`) shown on every monitor, regardless of the `skwdWall` toggle below - Mutter has no wlr-layer-shell support, so skwd-wall cannot render there.
- COSMIC writes the wallpapers through cosmic-manager (`wayland.desktopManager.cosmic.wallpapers`, `cosmic-wallpaper.nix`), static images only (`videoURL`/`gifURL` are ignored; an entry with only those uses the fallback wallpaper), independent of the `skwdWall` toggle (skwd-wall does not support COSMIC). Every `targetMonitor` that is a COSMIC output name (letters, digits, `_ . : -`) gets its own entry; `desc:` targets and unsafe names are skipped with a warning. cosmic-manager does not allow an `all` entry next to per-output ones, so the `*` fallback applies only when no named target exists (then as the single wallpaper on every output); with named targets, outputs without their own entry keep COSMIC's default.
- While `cachix.enable` is on, every NixOS host exposes `system.build.wallpaperAssets`, a folder collecting all wallpaper, gif and video files of `constants.wallpapers` (plus the fallback), of the host and of its specialisations, from the same downloads the desktop uses; CI pins it in Cachix per host (`wallpaper-assets-<host>`) so the cache never evicts them. One-off local pin: `nix build .#nixosConfigurations.$(hostname).config.system.build.wallpaperAssets --no-link --print-out-paths | CACHIX_AUTH_TOKEN=... xargs -I{} sh -c 'cachix push krit-nixos {} && cachix pin krit-nixos wallpaper-assets-$(hostname) {} --keep-revisions 1'`.
- Enabling `programs.skwdWall` installs and enables [skwd-wall](https://github.com/liixini/skwd-wall)/skwd-deck, a GUI-driven wallpaper daemon supporting per-monitor wallpaper types (static/gif/video/Wallpaper Engine scenes, mixed across monitors) with live hotplug persistence. When enabled, it takes over Hyprland, niri, MangoWM, driftwm and KDE Plasma completely - the declarative `wallpapers` setup below is fully disabled on those five, and whatever is chosen in skwd-wall's UI applies unconditionally to any present and future window manager among them. skwd-wall is x86_64-linux only; its per-monitor state (`outputs.json`, `monitors.json`, etc.) is owned entirely by its own daemon and is never touched by Nix.

### Static vs. gif vs. video: two engines, one priority order

On the wlroots WMs (Hyprland, niri, MangoWM, driftwm) each `wallpapers` entry can set `wallpaperURL` (static), `gifURL`, and/or `videoURL` at the same time. Only one is ever played per entry, chosen by priority **video > gif > static** - whichever most-specific field is non-empty wins, so setting a `videoURL` makes any `gifURL`/`wallpaperURL` on the same entry dead weight.

Two different tools render the result, split by content type rather than one tool doing everything:

- **`mpvpaper`** plays `videoURL` and `gifURL` entries (kind `video` in `mk-wallpaperd.nix`), with `loop mute=yes panscan=1.0`. It's an mpv wrapper, so it's the correct tool for anything with frames to decode/loop.
- **`awww`** plays `wallpaperURL` (static-only) entries.

**Why not just use mpvpaper for everything, including static images?** It technically can render a still image, but doing so hits [mpvpaper upstream issue #82](https://github.com/GhostNaN/mpvpaper/issues/82): with no next frame to advance to, mpv's render loop spins and pins a CPU core indefinitely. It's a bug, not a missing feature - but it makes mpvpaper the wrong choice for static content specifically. `awww` has no such issue and is purpose-built for static wallpapers, so both stay available and the engine is picked per entry based on which URL field is set. `awww-daemon` is only started when at least one entry is a still image.

Practical implication: only add a `videoURL`/`gifURL` to an entry when you actually want animated/video content there - leaving both empty is what keeps an entry on the `awww` static path.

---

## Multiple Desktop Environments

- **Hyprland** - default tiling window manager. HDR is opt-in only: fullscreen windows (Chrome, PWAs) never switch a monitor to HDR on their own; `SUPER+CTRL+SHIFT+H` toggles HDR on the focused monitor (the laptop panel declares 10-bit and HDR support in its monitor entry, so the toggle works there too), and HDR-aware web apps need a restart afterwards to see it. Hosts with a touchpad can set `programs.hyprland.touchpadClickfingerBehavior = true` for two-finger right-click (the laptop does). niri, MangoWM, GNOME and COSMIC have the same `touchpadClickfingerBehavior` option (unset keeps each one's own default); on KDE Plasma set `rightClickMethod = "twoFingers"` on an entry of `programs.kde.touchpads`.
- **niri** - scroll-based tiling windows manager.
- **MangoWM + mangowc** - Tiling window manager supporting a vast choices of tiling layouts.
- **driftwm** - trackpad-first infinite canvas compositor: windows float on an endless plane and each monitor is a camera on it. The startup apps are placed in an area per monitor (desktop) or just launched (laptop); the bar shows the title of the hovered window instead of workspaces. Keys match the other WMs, the upstream canvas keys stay where they do not clash.
- **Hotplugged monitors (Hyprland, niri, MangoWM)** - plugging in a monitor the host does not declare opens nwg-displays to arrange it; the chosen layout lasts until logout. `monitor-mirror` mirrors the focused output onto another one on niri and Mango, while on Hyprland mirroring is native in the picker.
- **KDE Plasma** - highly configurable, Windows-like launcher. The panel (bottom, auto-hide, pinned apps from `programs.kde.pinnedApps`) is created once per connected screen (plasma-manager `screen = "all"`), identical on every monitor. The monitor layout is declarative too (`programs.kde.monitors`: mode, refresh rate, scale, position, rotation, enabled/disabled and an optional `mirror` source per output, `"*"` fallback ignored), applied with `kscreen-doctor` at the start of each Plasma session; invalid layouts (duplicate outputs, missing mode, bad mirror source) fail the build. A host can opt in by declaring its fixed outputs; a host that declares nothing keeps Plasma's own automatic detection, and hot-plugged monitors always stay under System Settings' control.
- **GNOME** - simple, macOS-like launcher; familiar to Ubuntu/Mint users. The monitor layout of the fixed outputs is declarative too (`programs.gnome.monitors`, written to `/etc/xdg/monitors.xml`): it applies only when exactly the declared set is connected, so hot-plugged monitors stay under GNOME Settings' control; a host that declares nothing (or an incomplete layout, with an evaluation warning) keeps GNOME's default behaviour.
- **Cosmic** - system76's revisited GNOME (currently unstable - expect freezes and black screens on logout). Declarative through cosmic-manager:
  - Keybinds use the same constants as the KDE binds, with Super as modifier: terminal (Super+Return), browser, editor, file manager and the Vicinae launcher/clipboard/emoji binds. Super+M and Super+Shift+F toggle fullscreen, Super+Alt+A toggles maximize, Super+Shift+C closes, Super+Shift+M minimizes, Super+Delete locks the session and Super+Shift+Delete logs out (as on KDE). Super+Ctrl+3 takes a full-screen screenshot into the screenshots folder (grim) and Super+Ctrl+4 opens the interactive cosmic-screenshot overlay (Print keeps the COSMIC default). More binds go into `programs.cosmic.extraBinds`.
  - COSMIC's own default binds that duplicate ours (Super+Escape lock, Super+Shift+Escape logout, Super+q close, Super+F11 fullscreen, Super+t terminal) are unbound through `programs.cosmic.disabledDefaults`; an assertion rejects entries that would disable one of our own binds. The custom shortcut file is rewritten on every activation.
  - Idle follows the host's hypridle: the screen turns off after `services.hypridle.screenOffTimeout` (`cosmic-idle.nix`, via `wayland.desktopManager.cosmic.idle`) and automatic suspend is off. COSMIC has no idle dim and no idle lock, so `dimTimeout` and `lockTimeout` do not apply there. Coffee mode on COSMIC sets these timers to never while it is on and restores them on `coffee-off`.
  - The monitor layout is declarative too (`programs.cosmic.monitors`: resolution, refresh rate, scale, position, rotation and enabled/disabled per output, with a `"*"` fallback entry that is ignored), applied with cosmic-randr at the start of each COSMIC session; invalid layouts (duplicate outputs, missing mode, unsafe names) fail the build.
  - Input is declarative (`cosmic-input.nix`, compositor only): keyboard layout, variant and options come from the same constants as KDE and Hyprland, numlock is on at startup, and optional `programs.cosmic.keyboardRepeatDelay/Rate`, `touchpad*` (tap to click, natural scroll, disable while typing, acceleration profile, speed, clickfinger) and `mouse*` (natural scroll, profile, speed) options apply globally; unset options leave COSMIC's defaults, except the mouse acceleration profile, which defaults to `Flat`. A touchpad or mouse option rewrites that whole device-kind key (other fields back to libinput defaults), and the declared keys are rewritten at every activation, so GUI changes to them do not persist.
  - The theme follows the host's base16 scheme (`cosmic-theme.nix`): dark or light comes from `constants.theme.polarity`, the grey ramp and hues of the scheme fill COSMIC's palette slots, and the accent is base0D by default, a chosen base16 slot (`programs.cosmic.themeAccent`, e.g. `"base0E"`) or, with catppuccin on, the `catppuccinAccent` colour. Only colours are set (no fonts, radii, spacing or gaps; fonts keep coming from stylix). `programs.cosmic.followTheme = false` leaves COSMIC's built-in theme alone. The mapping is lossy: 8 greys are stretched over COSMIC's 11 neutral steps, and indigo and pink are mixes of neighbouring hues.
  - The panel and dock are declarative (`cosmic-panels.nix`): a top Panel and a bottom Dock reproducing COSMIC's current defaults on every output, plus the host's `pinnedApps` (via `programs.cosmic.pinnedApps`) as the dock's pinned applications. The panel list is replaced as a whole, so GUI panel edits are reverted at each activation and the panels restart on every rebuild. Autohide is set per component with `programs.cosmic.panelAutohide` (default `Never`) and `dockAutohide` (default `OnOverlap`); both accept `Never`, `OnOverlap` or `Always`.
  - Wallpapers follow the wallpaper rules above.

### Mouse acceleration

Mouse acceleration is off (libinput flat profile) in every Linux session: Hyprland, niri, MangoWM, driftwm, GNOME, KDE Plasma, COSMIC, the guest Xfce session, Ryoku, the SDDM greeter and the Xorg sessions. Touchpads keep their own behaviour, except on the weston SDDM greeter (hosts or specializations without Plasma) and on Ryoku's niri session, where one setting covers both. Hyprland has a single profile for all pointers, so the laptop touchpad is set back to adaptive by device name; another touchpad would be flat there until its name is added. macOS is not covered.

### Caelestia & noctalia shell
- Caelestia is available on Hyprland (x86_64 only)
- Noctalia is available on Hyprland, niri and MangoWM (x86_64 only)
- Potential incompatibility with waybar, hyprlock and similar is already handled and tested using `nixos-custom-shells`.

### Portals

xdg-desktop-portal backends are chosen per session through `<desktop>-portals.conf` (`modules/nixos/toplevel/xdg-portal.nix`): each of Hyprland, KDE, GNOME, COSMIC, niri, mango and driftwm gets its own backend order, and the Secret portal is routed to gnome-keyring everywhere. Interfaces a desktop does not support are routed to `none`, so xdg-desktop-portal's deprecated `UseIn=` fallback cannot pick another desktop's backend (e.g. kde.portal in COSMIC or mango); `test-portal-routing` checks the selected backend per session without switching. Pitfalls and a diagnosis recipe: `Documentation/usage/gotchas/xdg-desktop-portal-nixos.md`.

### Changing Desktop Environments Safely

> **Warning:** Disabling the DE you are currently using with `nixos-rebuild switch` will immediately drop you into TTY.

**Safe approach - build for next boot:**
```bash
cd ~/nix
sudo nixos-rebuild boot --flake .
# then reboot
```

**Emergency recovery (if already dropped to TTY):**
```bash
cd ~/nix && sw
```
If your normal user shell fails, log in as `root` and run:
```bash
cd /home/<your-user>/nix
nix-shell -p git --command "git config --global --add safe.directory '*'"
nixos-rebuild boot --flake .
reboot
```

**Issue: "File .../hyprland.conf would be clobbered"**
```bash
rm ~/.config/hypr/hyprland.conf && sw
```

---

## NixOS Specializations

Specializations are bootloader entries that apply an alternative NixOS configuration overlay at boot. Enabling the module adds the entry; the base system is unaffected unless that entry is selected. The following specializations are available:

- **`deep-focus`** - Replaces the Hyprland, Niri, Mango and driftwm autostart with browser, editor, file manager and terminal only (numbered workspaces on Hyprland, staggered launches on Niri and Mango; no chat app/YouTube) and turns swaync DND on. DND only takes effect when swaync is the active notification daemon (not under caelestia/noctalia).
- **`guest`** - Ephemeral guest session (see below).
- **`ryoku`** - Boot entry (x86_64-linux only) that runs the Ryoku desktop (its own Hyprland and niri sessions plus its shell) as a dedicated account `<user>-ryoku` with its own uid, home and Home Manager user. Unlike noctalia and caelestia it is a full specialization with a new user, not a conditional enable/disable inside your normal session. A generic module provides the entry; a personal layer declares the settings (look, power, idle), keybinds, clones and the fastfetch wrapper, while monitors and other volatile state stay in the Ryoku GUI. Full description: [features-ryoku.md](features-ryoku.md).
- **`safe-mode`** - Recovery specialization (boot entry tag `safemode-tty`): disables all compositors, display managers and theming, boots to a TTY login where IceWM starts via `startx`, forces bash/xterm/nano, switches the AirPlay receiver off, and installs a minimal rescue toolkit (mc, ncdu, parted, btrfs-progs, etc.).
- **`school`** - School boot mode as a dedicated account `krit-school` with its own uid, home, home-manager user, SSH and git signing identity, secrets and SDDM login; there is no `krit` user in it and nothing in it is owned by the personal user. The workspace is `$HOME` (`~/Projects`, year folders under `~/Documents/year`). Only the University OpenCloud spaces are mounted under `~/opencloud` (davfs), the SUPSI OneDrive is declared through rclone with its config in sops, tailscale is forced on, only Hyprland and KDE Plasma are offered, and Zen shows the University profile only (a fresh profile starts as plain Zen until it was opened once, quit and the next activation ran, i.e. after a reboot). The tools are plain Google Chrome and VS Code plus IntelliJ IDEA Ultimate as a Flathub flatpak (PWAs run through `google-chrome-stable --app`), plus Proton Pass, draw.io, Teams and the Claude, Discord, Vikunja and Sidra apps. The Claude stack runs with the personal MCP keys owned by the school user, and the Calendar and Gmail connectors work in the whole school home. Git signs with the university key only (no personal signer; the GitHub host key is pinned system-wide). Yazi go-to keys point at the school layout. KDE pins a school-specific launcher set (zen-beta, terminal, yazi, nvim, the iCorsi and SUPSI Portal PWAs, VS Code, IDEA, OBS, LocalSend), and LocalSend is enabled (port 53317 open on all interfaces). The public dotfiles are cloned into `~/dotfiles` on first login and the school Claude config is copied from the personal dotfiles-private checkout at boot. Ships moodle-dl (GUI), distrobox helpers for the course tools, VPN plugins, Wireshark and SUPSI printing (laptop). Details: [`Documentation/usage/gotchas/school-krit-school-user.md`](usage/gotchas/school-krit-school-user.md).
- **`secure-travel`** - Hardened travel mode: kernel sysctl hardening, GNOME-only desktop, browsers limited to Tor Browser and LibreWolf with its Privacy profile as the default (Zen, the PWAs and the stock Firefox/Chromium/Helium are forced off), MAC address randomization, strict firewall, Quad9 nameservers with opportunistic DNS-over-TLS. The VPN is Tailscale with a Mullvad exit node picked by hand (`tailscale exit-node list`, `tailscale set --exit-node=<name>`); a home-manager user timer sends a desktop notification every 2 minutes while Tailscale is not running or no exit node is set. This is advisory only, there is no kill switch. The firewall's allowed TCP/UDP port lists are forced empty, and inbound attack surface is switched off: sshd, avahi, localsend, the AirPlay receiver (uxplay), docker, LLMNR and mDNS in systemd-resolved, and GNOME remote desktop / user sharing. Bluetooth stays installed but the adapter is not powered on at boot (`autoEnableOnBoot` off), so headphones can be enabled at runtime. nix-ld, nix-alien and claude-code are disabled. Tailscale stays on (`tailscale0` is not a trusted interface and `openFirewall` is off), while the NAS consumers that need the tailnet (smb, opencloud-mount, sshfs, borg backups) are disabled in this specialization. Checked against the real hosts by `spec-real-hosts-security`.

---

## Ephemeral Guest User (Specialization)

A secure, non-persistent account for visitors, implemented as a **NixOS specialization** (`modules/nixos/specializations/guest.nix`). Selecting the `guest` specialization from the bootloader activates it without altering the main system.

- **Credentials**: username and password are both `guest`.
- **Autologin** the guest is already logged in after booting into the generation.
- **Hidden homes**: every boot writes `/home/.hidden` (`myconfig.home.hiddenHomes`) listing the home directories of the other boot modes (guest, ryoku, school) so file managers show only the current user's home.
- **Display scale**: the host sets `specializations.guest.scale` (laptop `1.5`) and the guest session applies it automatically at login, so guests never touch display settings.
- **Restricted**: no `sudo`, no access to the NixOS config.
- **Pre-loaded apps**: Firefox, file manager, text editor (Mousepad), screenshot tool and archive manager (File Roller).
- **Forced DE**: only Xfce (Wayland session on labwc, one workspace, bash login shell) is accessible; all other WMs/DEs are disabled by the specialization.
- **No krit services**: tailscale, sshd, avahi, localsend, uxplay, docker/podman, the NAS/cloud/Windows mounts, borg backups and the krit user-manager linger are switched off; the guest is not in the `networkmanager` group, is not allowed to use the nix daemon and cannot read the GitHub token secret (mode 0400).
- **Resource cap**: systemd slice limits the guest to 75% of the total RAM available and a lower CPU weight (90%).
- **Ephemeral home**: the entire home folder is stored in RAM (`tmpfs`) and wiped on every reboot/shutdown.
  - Advantages: protects SSD lifespan, guaranteed privacy (RAM clears on power loss).
  - Disadvantage: uses RAM (can cause freezes on low-RAM systems). The config caps the guest at 25% of system RAM.

To switch from RAM-based to disk-based wiping, remove the `tmpfs` `fileSystems."/home/guest"` block in `guest.nix` and replace it with a systemd oneshot service that `rm -rf`s and recreates `/home/guest` before the login screen starts.

---

## Flakes & Home Manager Integration

Fully declarative management of user dotfiles and applications via home-manager and support for flakes. Packages come from nixos-unstable by default; a permanent stable nixpkgs input (`pkgsStable`) is available to pin individual packages.

---

## Multiple Shells

Choose a shell per host: `bash`, `zsh`, or `fish`.

---

## Code-Drawn Videos with Claude Code

The [lemo-opuscar](https://github.com/lemomo-ai/lemo-opuscar) plugin is enabled for Claude Code in `~/momentary` only, so other workspaces carry no extra context. Pull the dotfiles and rebuild: the tools come from Nix and the plugin installs itself (the first time needs network).

---

## Default Applications

The apps opened for each file family are picked per host: the constants `terminal`, `browser`, `editor`, `fileManager`, plus the `mime` options `videoPlayer`, `audioPlayer`, `imageViewer`, `pdfViewer`, `docEditor`, `sheetEditor`, `slideEditor` and `archiveManager` (defaults mpv, gwenview, zathura, libreoffice, ark). Each value is a package name, a flatpak app id or a `.desktop` id; the chosen app is installed once and set as the MIME default.

- An app that a dedicated module already provides (e.g. `programs.firefox.enable`, a custom neovim module) is not installed a second time; the MIME default points at that module's desktop entry.
- On Plasma, `ark`, `gwenview` and `okular` are excluded from Plasma's own package set, so the role choice alone decides which of them is installed (a host that picks another viewer or archive manager does not get the default on top).
- An unknown name installs nothing and raises an evaluation warning; a role override that is not present falls back to the role's default with one warning.
- `mailClient` (default empty) sets the app for `mailto:` links and `.eml` files; give a flatpak app id that is in `services.flatpak.packages`, a `programs.appimages` pname, or a normal package name from `pkgs`/`pkgs.kdePackages` (e.g. `thunderbird`, `kmail`; installed into `systemPackages` unless an enabled program or user package already provides it). Empty, or an id that is not installed (warning only if other flatpaks are installed), keeps the Thunderbird-or-browser fallback.
- `extraAppPackages` installs extra packages for overrides given as a desktop id (e.g. `docEditor = "org.kde.kate.desktop"` with `extraAppPackages = [ "kate" ]`).

---

## Media Keeps the Session Awake

`services.media-idle-inhibit` (on by default) stops the screen from dimming, locking or switching off while video or audio is playing on Hyprland, Niri, Mango, driftwm and the Ryoku specialisation. A small user service watches PipeWire and tells hypridle (through the `org.freedesktop.ScreenSaver` D-Bus interface, or the Wayland idle-inhibit protocol if you pick that backend) to hold off. It is an idle inhibit only: manual suspend, closing the lid and the power key still work, and coffee mode behaves as before. You can ignore chosen apps and restrict it to chosen sinks.

---

## Power Button Locks the Session

`services.powerKeyLock` (opt-in, default off) turns a short press of the power button into a session lock on every desktop the repo supports, including ones not currently enabled, so any desktop enabled later works directly: logind `HandlePowerKey = "lock"` plus the per-session override where the desktop takes the key itself (Niri, GNOME, KDE Plasma, COSMIC). A long press still powers the machine off. Coffee mode does not block it.

## Waybar Calendar Popup

On every waybar (Hyprland, niri, Mango, driftwm) a left click on the clock switches its format and a right click opens or closes a calendar popup; the clock has no hover tooltip. The popup always opens on the current month with **Year**, **Month** and **Week** tabs that share one selection, and a **Today** button jumps back.

- Month view steps the month and the year separately and shows week numbers on the right. Clicking the year (also in Year view) opens a grid of 12 years with range paging.
- Year view shows all 12 months; clicking one opens it in Month view. Week view shows the 7 days with a week stepper.
- The scroll wheel steps the month, week or year of the current view, or the year when over the year stepper.
- Esc, a click outside or another right click on the clock closes it and forgets the selection.
- Week start and month and day names follow `constants.mainLocale` (Sunday when unset or unknown), not `LC_TIME`. Week numbers are ISO when weeks start on Monday, otherwise Sunday-based (`%U`).

---

## Waybar File Shelf

A temporary place for files on every waybar, left of the volume control. Drop files or folders on its icon (from a file manager, Yazi or a browser link to a local file), then drag them out later, also from another workspace. Files are only referenced and copied, never moved.

- Press and drag the icon to take everything; click it to open the list.
- In the list: Shift and Ctrl selection (**Deselect** drops it, **Pin N** pins it all, **Unpin all N** releases every pin), pins (kept after a drag and by **Clear**), ✕, a filter by type, and **Paste** or Ctrl+V for copied files.
- What leaves the shelf stays under **Recently removed** (7 days, at most 500); **Undo** brings back the last drag; **Clear all** (two clicks) empties that list.
- The list survives reboots. `Esc`, the icon or another bar popup closes it; a click outside does not.

---

## One Bar Panel at a Time

On every waybar at most one popup or window opened from the bar is up: the calendar, the control center, the file shelf, the swaync panel, btop, the volume mixer, the network editor, and from the control center the Bluetooth manager and the airplane-mode list. One click on another closes the current one and opens the new one; a second click on the same one closes it.

- Other clicks on the bar (coffee, mute, clock format, window title, do not disturb) close what is open and still do their job in that click; do not disturb leaves the swaync panel open. Workspace buttons and empty bar space leave a popup open.
- Only windows the bar opened are closed: a mixer or terminal started elsewhere is left alone.
- The swaync keyboard shortcut follows the same rule.
- swaync is built with a small patch so that its panel does not block the bar on the other monitors.

---

## File Dialog Sidebar

The upload/open dialog of apps such as the browser or the WhatsApp client shows shortcuts to `~/nix`, `~/momentary` and `/mnt` (GTK, GNOME and COSMIC dialogs; KDE uses the Dolphin places, which already list them).

## Clock and Date Format

A host picks its clock and date format independently of the language of its numbers and units. `services.locale` sets each glibc locale category on its own (every category defaults to `en_US.UTF-8`); the hosts keep the Italian-Swiss numbers, currency, units and paper, and set the time category (`LC_TIME`) to `en_IN`, which gives a 12-hour clock with AM/PM and day-month-year dates with English names. One locale carries the clock and the date order together, so they cannot be split.

- The SDDM themes (`services.sddm-astronaut`, `services.sddm-pixie`, `services.sddm-qylock`) and the lock screen (`services.hyprlock`) draw their own clock and ignore `LC_TIME`, so each has a `use24HourClock` option (default `false` = 12-hour). The options are independent: the login screen can be 24-hour while the lock screen is 12-hour, and the other way round.
- Both hyprlock variants (catppuccin and plain) share one clock and one date definition, so they always show the same format.
- Tests pin the defaults, an explicit value equal to the default, a different value and the mixed cases on the real generated files, and they guard the `en_IN` spelling that the glibc build needs.

---

## SDDM Themes

Three greeter themes, at most one enabled per host (`services.sddm-exclusive` fails the build on any pair or on all three): `services.sddm-astronaut` (embedded themes), `services.sddm-pixie` and `services.sddm-qylock` ([qylock](https://github.com/Darkkal44/qylock) themes, e.g. `pixel-hollowknight`, chosen with `theme`). Each takes an optional custom `background` from `users/<user>/src/sddm/` with build-time readability tweaks; for qylock the background must match the theme's kind (video or image), and the scrim strength is measured on the first frame.

---

## YubiKey Login, sudo and Lock Screen

`services.yubikey-auth` (opt-in) lets a YubiKey replace the password at the SDDM login (any theme), `sudo`, graphical authentication popups and the hyprlock lock screen. The key always asks for its PIN and a touch, so touching it alone never unlocks anything, and the password keeps working as a fallback. The accepted keys are listed as sops secrets, so adding a key or reusing one on several machines needs no code. The key mappings are rendered into `/run` from sops, root-owned, so nobody can add a key without root. Signing and sops decryption are not touched. Logging in with the key does not unlock the gnome-keyring, which asks for its password once per session.

---

## Gaming

One toggle (`krit.programs.gaming`) sets up PC gaming on NixOS: Steam with Proton-GE, Lutris, Heroic, Bottles, Prism Launcher, Wine with winetricks, GameMode, Gamescope, MangoHud/GOverlay, Xbox (`xone` and `xpadneo`, each switchable), DualSense/DualShock (motion-sensor devices hidden, hidraw access for the logged-in user) and Steam Controller support, umu-launcher, NTSync device access, split-lock mitigation off, DXVK HDR enabled, and per-vendor GPU extras chosen by the required per-host `gpu` option (`amd` with optional LACT, `nvidia`, `intel`). Re-downloadable game data and runners are left out of the NAS backup while Proton/Wine prefixes, saves, mods and launcher configs are kept. On btrfs hosts where snapper manages `/home` (overridable per host with `gamesSubvolume`), Steam's `steamapps/common` lives in its own nested subvolume, so snapshots of `/home` never pin deleted games while `compatdata` and `shadercache` stay snapshotted; an existing directory is migrated by reflink copy (not while Steam runs, and never through symlinks; the service runs as the user) and the subvolume is never deleted automatically (manual `btrfs subvolume delete`). The `elite-profiles` command backs up and edits the onboard profiles of an Xbox Elite Series 2 over a USB cable (button remaps, color, stick curve presets, vibration; trigger ranges are read only).

## Second Data Disk for Games

`krit.services.data-disk` (opt-in, takes the btrfs filesystem UUID) mounts a second disk at `/mnt/data/games` and `/mnt/data/files` (private to the user). Both mounts are `nofail`: without the disk the system still boots and the empty mount points are not user-writable, so nothing is silently written to the main disk. `~/Games`, the default of Heroic and Lutris, links to the disk; a Steam library there is added once by hand. Snapper and the NAS backup cover it like the home directory: Proton prefixes, saves and `files` are kept, while game installs live in nested subvolumes or are excluded. Off in the guest and school specializations.

---

## In-Case Sensor Panel

`services.sensor-panel` (off by default) turns a small screen mounted inside the PC case into a static CPU/GPU dashboard: temperatures, coolant temperatures, usage and a per-thread load grid, in the host's base16 colours. The panel is never a usable monitor, so no window, cursor or wallpaper can end up on it: its EDID is patched to mark it non-desktop and the dashboard draws on it through a DRM lease. It runs under Hyprland, Niri and Mango (not KDE or driftwm) and goes black when the main monitors power off.

Each host has to supply its own patched EDID for its panel (see `hosts/nixos-desktop/sensor-panel-edid/`) and name its own sensors.

---

## Discord with Equicord (Nixcord)

The official Discord client is installed and configured declaratively through the Nixcord flake (`programs.discord`, personal plugin set in `krit.programs.discord`). Equicord and its plugin settings come from the Nix configuration on all hosts, so the plugin list is the same everywhere; Vesktop stays a separate install.

## ZapFast (WhatsApp)

Karere (Flathub `io.github.tobagin.karere`, a GTK4/libadwaita WhatsApp Web client with multi-account support and hardware-accelerated video) is the default WhatsApp client on the desktop and laptop: it is installed through the common Flatpak module, started with the Hyprland, Niri, Mango and driftwm sessions on the chat workspace (the second monitor on the desktop Mango and driftwm sessions) and pinned in the KDE, GNOME and COSMIC launchers. ZapFast stays available: set `programs.zapfast.enable = true` on a host to use it instead (or as well).

ZapFast, a native Rust WhatsApp client, is installed from nixpkgs through Home Manager's `programs.zapfast` module (optional `settings` merged into its writable `settings.json` on activation). Its colour theme is generated from the host's Stylix scheme (accent from the Catppuccin accent when Catppuccin is on), and the interface language follows the host locale, Enter inserts a newline and Ctrl+Enter sends, attachments stay in ZapFast's cache (`~/.cache/zapfast`) and "Save as…" exports a single file where you choose, so nothing is written to `~/Downloads` automatically, and the chat wallpaper is that theme's chat colour with the doodle pattern (a picture wallpaper is per linked number and stays a setting in the app). GIF search is optional: add a free GIPHY key (developers.giphy.com) as `zapfast_giphy_key` with `sops users/krit/common/sops/krit-common-secrets-sops.yaml` and it is wired in through sops-nix without entering the Nix store; without the key everything else works unchanged. When enabled it starts with the Hyprland, Niri and Mango sessions, and it is switched off in the school boot mode; on the desktop and laptop it is currently off in favour of Karere, whose window rules sit next to ZapFast's.

## AppImage Apps

`programs.appimages` installs upstream AppImages that nixpkgs does not package, from an `apps` list (`pname`, `version`, `url`, `hash`, `extraPkgs`, optional `execArgs`, default `--no-sandbox`). Each one is downloaded with a pinned hash, wrapped with `appimageTools.wrapType2` so it runs on NixOS, and exposed with the AppImage's own desktop entry and icons, so it appears in the launcher like any other application. Shared apps (currently Actual Budget, Flectar Mail and Rusty Teams) live in `users/krit/nixos/services/appimages-common.nix`, enabled by `krit.services.appimages-common` on the desktop and laptop; each host's own `appimages.apps` list adds host-specific ones and is currently empty. Flatpak works the same way through `programs.flatpak` (apps, remotes, per-app permission overrides, weekly auto-update): any module can contribute apps and switch it on, and the lists merge. The school session uses its own small AppImage and Flatpak set (Rusty Teams; Visu, Vish, DevToolbox) independent of the personal modules.

## AirPlay Receiver (UxPlay)

`programs.uxplay` turns the PC into an AirPlay mirror and audio receiver for iPhones and iPads (one direction only: phone to PC). It is launched manually with the `uxplay-mirror` wrapper, asks for a PIN and remembers registered clients, and an optional fixed device ID keeps pairing valid across network changes. Enabling it turns on avahi system-wide and opens the AirPlay ports (TCP/UDP `basePort`..`basePort+2` plus mDNS), whether or not the wrapper is running; the guest, secure-travel and safe-mode specialisations force it off and school leaves it on. Discovery needs mDNS on the same network segment, which networks with client isolation block.

## USB Screen Mirroring (iPhone/iPad)

`programs.usbMirror` (generic name, Apple devices only; Android is not supported) mirrors any iPhone or iPad connected over USB to the PC (view-only), using a pinned qvh (QuickTime-over-USB) build piped into mpv. The `usb-mirror` wrapper and its launcher entry detect an Apple USB device, activate mirroring, wait until the device is ready, stream, and retry after the device re-enumerates. It enables `services.usbmuxd` (running as root by default, via `usbmuxdUser`) and a uaccess udev rule (both behind options), and can be tuned with window title, player arguments, always-on-top, timeouts/retries and device pinning by UDID. Pairing records (`lockdownDir`) are persisted when impermanence is enabled, so the device stays trusted across reboots. Unlike the AirPlay receiver it needs no network, only a cable.

## iPhone/iPad File Access (USB)

`programs.iosDevice` mounts any connected iPhone or iPad under `/run/media/<user>/<device name>/`, read-write, so Dolphin, yazi (`g r m`) and the shell see the same folders: `Media/` for photos and media, `Apps/<app>/` for the Documents of apps that support file sharing. Cable only; the device must be unlocked and trusted once.

## Removable Media Automount

On NixOS, every external drive (USB sticks and disks, SD cards, optical discs, several at once, encrypted volumes with a passphrase prompt) is mounted under `/run/media/<user>/` as soon as it is plugged in, with a notification, whatever file manager is used. Internal disks are not touched. iPhones and iPads are mounted there too.

## NAS External Disks

With `krit.services.nas.smb` enabled, a disk plugged into the NAS shows up by itself under `<mountRoot>/smb/<user>/usb/<label>` on NixOS (`<mountRoot>/smb/usb/<label>` on Darwin), and its folder is removed after it is ejected on the NAS or unplugged. The NAS is checked every 15 s (60 s on Darwin).

## Drag, Drop and Copy in Yazi

Dragging files into Yazi shows **COPY** and **MOVE** drop zones. The open menu's **Copy** takes every selected file and also puts the files on the system clipboard, so they can be pasted in a file manager or the file shelf. `Esc` while selecting a range with `v` ends the range and keeps earlier ones.

## Safe Eject in Yazi

On Linux, `u` `u` in yazi ejects the USB or SD drive holding the hovered item: it unmounts it and powers it off, never by force. Normal folders, internal disks, NAS and cloud mounts and iPhone/iPad mounts are left alone and only get a notification.

## Network Printing

`krit.services.printing` declares driverless (IPP Everywhere) CUPS queues for the printers listed per host in `printing.printers` (name, address, ppdOptions): the HP OfficeJet Pro 8120e (A4, duplex) and the EPSON SC-P600 (A4, one-sided only), both on another VLAN, so mDNS discovery and cups-browsed are deliberately off. The HP is the default. Queues are registered by a non-fatal `krit-printers` oneshot (at boot and once per NetworkManager `up` / `connectivity-change` event, ignoring connectivity NONE; no timer, no loop), not by `hardware.printers.ensurePrinters`, so an unreachable printer (away from home, printer off) never fails `cups.service` and queues appear on the next network event once the printer answers. The module stays active in the school specialisation (it is also booted at home). On the laptop's school spec (`fallbackPrinter = DTI_PRINTERS`) the default is re-picked once per such event (2 s bound, DNS included, HP fallback on any failure, `lpadmin -d` only on change): the SUPSI queue if `printers.supsi.ch` answers on port 445 within 2 s, otherwise the HP, whether or not the HP is powered on. Printers marked `scanner = true` (the HP) are also scanned: `hardware.sane` with the `sane-airscan` backend (stock `escl` disabled), a static `https://<address>:443/eSCL` device with discovery off, and `simple-scan` installed; the printer advertises up to 300 dpi for the feeder and 1200 dpi for the flatbed. The simple-scan defaults are declared (1200 dpi, JPEG quality 100, text, A4, both sides, PDF). `network-tools` has the SANE/eSCL CLIs.

## Airplane Mode

On NixOS hosts with NetworkManager, `airplane` turns off only Wi-Fi or every radio (Wi-Fi, WWAN, Bluetooth and the rest) and confirms the result by reading each radio back. Run it with no argument for a menu, or use `airplane-on` / `airplane-off`. On waybar it is a tile in the control center: left click (then a second click to confirm) toggles with the last chosen scope, right click picks the scope, and the control-center icon turns yellow while a mode is on. On a machine with a battery, the pill also shows the charge percentage next to the icon.

---

## Optional BTRFS Snapshots

- Enable snapshots with a host-specific retention policy.
- Only available if installed using BTRFS filesystems.
- Neither the filesystem nor the snapshots module are mandatory - if you use a different filesystem, keep the variable `false` or remove the module entirely.

---

## BTRFS Scrub

- Every host with btrfs filesystems gets an automatic monthly scrub of one mount point per btrfs device (set in `common-configuration`, nothing to enable); hosts without btrfs get none.

---

## Single Secret Service Provider

- gnome-keyring is the only `org.freedesktop.secrets` provider on every host and in every DE/WM session, unlocked at login through PAM (login and sddm). In the guest specialisation the keyring is started but stays locked, since autologin has no password; the guest gets one new-keyring password prompt per boot.
- KWallet is not a second store: `kwalletd6` runs only as a compatibility frontend into gnome-keyring, `ksecretd` is off and its D-Bus names are stubbed.
- gcr-ssh-agent is the only SSH agent; gpg-agent keeps GPG only.
- The Secret portal is routed to gnome-keyring in every session, and all Chromium/Electron apps are pinned to `--password-store=gnome-libsecret` (`modules/nixos/toplevel/libsecret-pinning.nix`).
- Details and pitfalls: `Documentation/usage/gotchas/secret-service-single-provider.md`.

---

## SOPS-nix Secret Management

- SOPS is pre-wired in `flake.nix`; `.sops.yaml` contains the structure for adding host-specific keys.
- For new hosts reusing the `nixos-desktop` name: wipe its existing content, generate a new host key, and re-invite the host:
  ```bash
  nix-shell -p ssh-to-age --run "ssh-to-age < /etc/ssh/ssh_host_ed25519_key.pub"
  sops updatekeys hosts/nix-desktop/optional/host-sops-nix/<hostname>-secrets-sops.yaml
  ```

---

## Shared Folder Between Boot Modes

`/srv/shared` is one folder that all your own accounts share: put a file there in the default profile, boot school or Ryoku and open `~/Shared` to find it. Everyone listed can read, write, delete and run anything in it, whoever created the file (a small background service keeps the group permissions right). The guest account has no access, and the folder survives reboots on the impermanence hosts. Details: [`possibilities.md`](usage/denix/possibilities.md) (`services.shared-folder`).

## Impermanence

Root (`/`) is wiped clean on every reboot via `tmpfs`. System drift is impossible; the system is always in a known declarative state.

### How to Persist Data

Add directories or files to your host config:
```nix
environment.persistence."/persist" = {
  directories = [
    # folders to keep across reboots
  ];
  files = [
    "/etc/machine-id"
  ];
};
```

### Critical Requirements

1. **Declare passwords** - `/etc/shadow` is wiped on reboot, so passwords must be set in Nix code.
2. **SOPS key path** - point SOPS to the physical `/persist` path to avoid a boot-time race:
   ```nix
   sops.age.sshKeyPaths = [ "/persist/etc/ssh/ssh_host_ed25519_key" ];
   ```
3. **`/persist` must exist** - both manual partitioning and disko configs already create this mountpoint.

---

## Lanzaboote (signed boot, optional)

A host can switch from GRUB to systemd-boot with signed lanzaboote stubs via `services.lanzaboote.enable`; the choice is independent of whether firmware Secure Boot is turned on (`services.lanzaboote.secureBoot`). The stub checks the kernel and initrd by hash on every boot, signing keys live in `/persist` and stay out of the backups, and the boot menu entries cannot be edited at boot (the kernel command line is fixed, `editor` is off), the boot menu length and console mode are per-host options (`configurationLimit`, `consoleMode`). Key creation and enrollment are manual steps, documented with recovery paths in `Documentation/usage/secure-boot/lanzaboote.md`. Because systemd-boot cannot list a Windows that sits on another disk's boot partition, `reboot-to-windows` looks up the Windows firmware entry, sets it as the next boot and reboots.

## Clone Install (new hardware)

`nixos-desktop` and `nixos-laptop` can be reinstalled on another PC, next to the original or as its replacement, from a live USB stick. The clone is the original's whole config with only the host name changed (`nixos-desktop-2`, `nixos-laptop-2`) and a generic, label-based disk layer, so the originals are never modified. The installer (`clone-install` on a custom ISO built with `nix build .#installer-iso`) classifies every disk, refuses to touch Windows or other systems unless told so, can install into the free space next to Windows, restores the host and user keys from a passphrase-encrypted bundle (`nix run .#make-bundle`), joins the tailnet, uses the Attic cache, creates and enrolls its own Secure Boot keys and leaves the repository with full history at `~/nix`. Guides: `Documentation/installation/clone-install.md`, `clone-post-install.md` and `clone-retire-and-promote.md` (promotion to the original name: `templates/installer/promote.sh`, dry run by default, covers the repo edit, the NAS borg folder rename and the tailnet name check/rename, and prints the remaining manual steps).

## Cachix Support

Pre-built binaries for this config are hosted on [Cachix](https://app.cachix.org/). With a good internet connection, builds are significantly faster and don't depend on local hardware.

CI also pulls from and pushes every build to a self-hosted Attic cache on the NAS (just before Cachix), through an ephemeral, tightly scoped Tailscale node; the host kernels live only there. The machines pull from it locally.

---

## Multi-Architecture Support

> ⚠️ **Best-effort only.** No physical `aarch64-linux` or `aarch64-darwin` (Apple Silicon) machine is available for testing. Cross-compatibility is included where possible but cannot be guaranteed at any given moment. Open an issue if you encounter a problem.

- `x86_64-linux`
- `aarch64-linux`. For this architecture there are some tests suits that enable the majority of modules and evaluate, this should catch most of the incompatibilities
- `aarch64-darwin` (macOS via nix-darwin)

---

## Tests & CI

- `templates/tests/` holds auto-discovered tests (`nixos/`, `common/`, `darwin/`): every folder with a `check-*.sh` and/or `*_test.nix` is one test, with an optional `test.conf` (CI group, timeout, platforms). There is no registry to edit, and a folder matching no pattern is an error.
- Run them with `bash templates/tests/run-tests.sh` (`--parallel`, `--fast`, `--list`, `--only <name>`, `--keep-logs`, `--prune-only`). Logs land in `~/.local/state/nix-tests/<timestamp>-<sha>/` (with a `latest` link) and old runs are pruned (20 runs / 60 days / 500 MB).
- Coverage includes the spec contracts (guest, secure-travel, school), secret service, wallpapers and the wallpaper supervisor, the screenshot folder being identical across every DE/WM/shell, keybind conflicts, NAS mounts, tailscale, state-version freeze, and cross-arch evaluation.
- In CI, `tests-nixos.yml` and `tests-darwin.yml` build a matrix from the same discovery, run each test with a per-test timeout and a complete log, upload the logs as an artifact, and fail the leg when any test fails. A final job sends a Discord report with the logs attached. See `Documentation/usage/ci/build-workflows.md`.
