---
name: gnome-cosmic-default-packages
description: Which GNOME/COSMIC packages nixpkgs installs outside excludePackages (module-option-only), and which are excludable; both DEs are off on the hosts, but laptop's secure-travel specialisation enables GNOME
metadata:
  type: reference
---

GNOME (nixos/modules/services/desktop-managers/gnome.nix) and COSMIC (desktop-managers/cosmic.nix) install packages in three ways. Only the first two are removable via `environment.{gnome,cosmic}.excludePackages`.

- **Excludable via excludePackages**: GNOME core-apps/core-shell-optional/games lists (`removeExcluded`), `notExcluded` services (sushi, gnome-disks, seahorse, sysprof); COSMIC optional list (cosmic-viewer, cosmic-reader, cosmic-monitor, cosmic-screenshot, playerctl, pulseaudio, alsa-utils, ...).
- **Core (warning only, suppressed by showExcludedPkgsWarning=false)**: COSMIC corePkgs (cosmic-files, cosmic-app-library, cosmic-launcher, cosmic-osk, ...). Repo already excludes cosmic-files and cosmic-app-library.
- **Not excludable via excludePackages**: `mkDefault true` service enables and unconditional installs: services.gnome.{gnome-remote-desktop, gnome-user-share, gnome-browser-connector, gnome-initial-setup} (gnome.nix core-shell block); services.gnome.evolution-data-server pulls evolutionWithPlugins into systemPackages (evolution-data-server.nix). Disable via the module option.

**Why:** the duplicate-apps audit (2026-12-14) found evolution-with-plugins installed on nixos-desktop despite the single-mail-client policy; the EDS service itself is needed by gnome-calendar/gnome-contacts.

**How to apply:** use `services.gnome.<svc>.enable = false` for the non-excludable ones (modules/nixos/toplevel/gnome.nix already disables gnome-remote-desktop; secure-travel.nix forces remote-desktop and user-share off). Both hosts set `programs.gnome` and `programs.cosmic` enable = false (hosts/*/default.nix), but the secure-travel specialisation (enabled on nixos-laptop) forces GNOME on, so the GNOME facts still apply there.

Also: cosmic-binds.nix uses pkgs.cosmic-screenshot (keybind), so that one must stay while COSMIC binds exist. net.nix installs networkmanagerapplet explicitly (not a DE leftover).
