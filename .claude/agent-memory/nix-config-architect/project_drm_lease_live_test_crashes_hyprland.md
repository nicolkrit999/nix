---
name: sensor-panel-design-and-aquamarine-patch
description: nixos-desktop sensor panel (non-desktop EDID + DRM lease), sensor mapping, ACTIVE aquamarine patch and its removal condition
metadata:
  type: project
---

`myconfig.services.sensor-panel`, enabled on nixos-desktop only. DP-3 has a non-desktop EDID and the app draws through a DRM lease: it must never be a normal monitor. Runs under Hyprland, niri, mango; not KDE (incl. entertainment spec), driftwm, guest or safe mode. `nct6687` SMBus 1 = CPU loop, SMBus 0 = GPU loop (proven 2026-12-30 by unplugging each header; Thermistor 15/16 are not the loops).

ACTIVE patch `aquamarine-refused-lease.patch` (Hyprland only): remove once aquamarine's `CDRMLease::create` no longer revokes a lease the kernel never granted.

**Why:** a refused lease segfaulted the user's Hyprland session during a live test.

**How to apply:** never live-test DRM leases in the user's session; verify offline (`sensor-panel --render`, VM test in `~/momentary/sensor-panel/aquamarine-vm-test/`; check the folder exists first; if it is missing ask the user to copy it from the NAS).
