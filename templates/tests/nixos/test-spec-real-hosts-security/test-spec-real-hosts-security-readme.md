# test-spec-real-hosts-security

Security and isolation contracts of the guest, secure-travel and entertainment specialisations, plus localsend wiring. The folder name is historical: no real host is read. Everything is evaluated on from-scratch fixture hosts whose base turns on whatever the specialisations must turn off.

## Run

Via the suite runner (from the repo root): `bash templates/tests/run-tests.sh --only nixos-spec-real-hosts-security` (name as shown by `--list`); the direct command is below.

From the repo root:

```bash
bash templates/tests/nixos/test-spec-real-hosts-security/check-nixos-spec-real-hosts-security.sh
```

Or from inside the directory:

```bash
bash check-nixos-spec-real-hosts-security.sh
```

Needs `nix`, `jq`, `bash`. Eval-only (no builds), one evaluation, about 20 s on the desktop.

## How it works

`01-scenario-spec-security.nix` builds its host with `lib/fixture-personal.nix` and enables the `guest` (scale 1.25 on output `DP-9`), `secure-travel`, `safe-mode`, `deep-focus`, `entertainment` and `home` specialisations. The base forces on everything they must turn off: tailscale, localsend, openssh, avahi, docker, podman, the krit nas/cloud/mount modules, openlogi, thunderbird, every DE, snapper and autotrash units, a fake `touchpad-haptics-rebind-boot` unit and extra `/persist` entries. Further small hosts cover the default guest scale and localsend on/off. It exposes `results`, an attrset of `label -> "ok" | "FAIL: ..."`, each wrapped in `tryEval`.

`check-nixos-spec-real-hosts-security.sh` evaluates `results` once, prints a PASS/FAIL line per check, refuses to pass below 120 checks and exits non-zero on any failure. `control:` rows prove the base really has on what a specialisation turns off.

Guest checks compare independent sources (uid vs gid vs tmpfs `uid=`/`gid=` options vs slice name; AccountsService session vs `defaultSession`) rather than hardcoded literals.

secure-travel keeps tailscale on (it is the VPN, an exit node is picked by hand) but outbound only: `openFirewall` off, no trusted interfaces, empty firewall port lists, NAS consumers off, bluetooth available with the radio off at boot. A user timer warns while no exit node is active.

## Checks

### Every specialisation
| Check | Expected |
|-------|----------|
| guest, secure-travel, entertainment, safemode, deep-focus, home | each exists (control) and has no failing `assertions`, with the laptop borg module off and the common sops secrets on |

### guest
| Check | Expected |
|-------|----------|
| uid / gid | `users.users.guest.uid == 2000`, `users.groups.guest.gid == uid` |
| `/home/guest` | tmpfs, `uid=`/`gid=` match user/group, `mode=700`, `nosuid`, `nodev` |
| `systemd.slices` | has `user-<uid>` |
| network services | `myconfig.services.tailscale`, `services.tailscale`, `myconfig.services.localsend`, openssh, avahi, docker, podman all `false` |
| krit modules | claude-code-wrappers, cloud (googleDrive, onedrivePersonal, pcloud, protonDrive), nas (desktop/laptop borg backup, opencloud-mount, smb, sshfs), windows-mount all `enable == false` (one row per path) |
| nix | `nix.settings.allowed-users == [ <main user> ]`; sops `github_fg_pat_token_nix` mode `0400` |
| persistence | guest `/persist` directories lack linger, docker, containers, tailscale, flatpak and snapper dirs |
| background units | guest has no `flatpak-managed-install`, `nh-clean`, `snapperd`, snapper timers or `cleanup-trash` units and the openlogi and thunderbird modules are off (controls in the table below) |
| display manager | autoLogin enabled for `guest` (user exists), `defaultSession == xfce-wayland`, xfce enabled, `xfce.enableWaylandSession` true |
| labwc session files | tmpfiles `L+` links for `~/.config/xfce4/labwc/rc.xml` and `autostart` point at store files, the three config dirs are created owned by `guest`; the autostart text (read from the `.drv`, no build) imports the env via `dbus-update-activation-environment`, starts `guest-session.target` and always runs `guest-welcome`; `systemd.user.targets.guest-session` binds, wants and precedes `graphical-session.target`; no `xdg-desktop-portal` Requisite drop-in |
| scale | `guest-scale.desktop` and the `guest-scale` call in the autostart exist exactly when `specializations.guest.scale != 1.0`; the configured scale and `scaleOutput` reach the script; the default scale leaves neither entry nor call; `guest-haptics-rebind.desktop` exists exactly where the base has `touchpad-haptics-rebind-boot` |
| shell | `guest` login shell is `bashInteractive` |
| groups | guest not in `wheel`; `extraGroups` are `audio` and `video` only |
| packages | no `zenity` in `systemPackages`; no `guest-welcome.desktop` XDG autostart entry (the welcome runs from the labwc autostart) |
| AccountsService tmpfiles rule | contains escaped `[User]\nSession=<session>\n`, no real newline, session equals `defaultSession` |
| guest hidden home | the guest spec's `/home/.hidden` does not list `guest`; the base lists it |
| DEs | hyprland, niri, mango, gnome, kde, cosmic all `false` |
| stylix, bluetooth | `false` |
| tags / controls | tags contain `guest`; base has no guest user; control: the autostart text reader returns a non-empty script |

### secure-travel
| Check | Expected |
|-------|----------|
| sysctl | 23 hardening keys (kptr, dmesg, sysrq, perf, bpf, ptrace, redirects, source route, rp_filter, icmp echo broadcasts, syncookies, martians) have the documented values |
| root | `hashedPassword == "!"`, `hashedPasswordFile == null` |
| firewall | enabled, allowed TCP/UDP ports `[]`, `logRefusedPackets` |
| NetworkManager | wifi/ethernet `macAddress == "random"`, no dispatcher scripts |
| resolved | `DNSOverTLS == "opportunistic"` |
| docker | `virtualisation.docker.enable == false` |
| tailscale firewall | `services.tailscale.openFirewall == false`, `trustedInterfaces == [ "lo" ]` |
| bluetooth | `hardware.bluetooth.enable` and `services.blueman.enable` true, `powerOnBoot == false` |
| exit node warn | user service `secure-travel-exitnode-warn` exists and runs the warn script; timer `OnActiveSec=45s`, `OnUnitActiveSec=2min`, `WantedBy=graphical-session.target` (control: absent in base) |
| Proton VPN | no proton+vpn package in system or home packages, no proton autostart entry (controls: detector matches only vpn names, guest autostart detector sees entries) |
| resolved | `LLMNR == "false"`, `MulticastDNS == "false"`, `Domains` does not contain `~.` (inert without global `DNS=`; the `DNSOverTLS`/`LLMNR` checks on the same attrset are the controls) |
| GNOME sharing | `gnome-remote-desktop` and `gnome-user-share` disabled |
| tor-browser | in systemPackages on x86_64 |
| trayscale | `trayscale` in the krit `home.packages` (exit node picker, GNOME session has no WM-gated copy) |
| tailscale | `myconfig.services.tailscale.enable == true`, `services.tailscale.enable == true`, `tailscale0` not trusted |
| DEs | gnome only |
| localsend | `myconfig.services.localsend.enable == false`, `programs.localsend.enable == false` |
| controls | helper detects mismatch |

### Controls (the fixture base has everything on)
| Check | Expected |
|-------|----------|
| base exposure | control: tailscale, localsend, openssh, avahi, docker, podman on in the base; guest has them all off |
| base openlogi / thunderbird | control: both on in the base; off in guest |
| base DEs | control: all six DEs on in the base; none in guest |
| base krit modules | control: every existing krit nas/cloud/mount module on in the base; none in guest |
| background units | control: base has `nh-clean`, `snapperd`, snapper timers and `cleanup-trash`; guest has none |
| persistence | control: base persists the excluded dirs; guest `/persist` is exactly the kept directory |
| allowed-users | control: base differs from `[ user ]`; guest equals `[ user ]` |
| PAT mode | control: base `0444`; guest `0400` |
| root | control: base root not locked; secure-travel `hashedPassword == "!"` |
| tailscale firewall | control: base `openFirewall` true and `tailscale0` in `trustedInterfaces`; secure-travel closed with `tailscale0` not in `trustedInterfaces` |
| secure-travel off-switches | docker, localsend, openssh, avahi on in the base and off in secure-travel; gnome the only DE while the base has all |
| localsend | enabled fixture sets `programs.localsend.enable`, opens TCP and UDP 53317 and installs the package; control: disabled fixture has 53317 closed and the program off |

### entertainment
| Check | Expected |
|-------|----------|
| DEs | only kde enabled |
| tags | contain `entertainment` |
