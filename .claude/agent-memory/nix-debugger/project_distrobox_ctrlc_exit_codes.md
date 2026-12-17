---
name: distrobox-ctrlc-exit-codes
description: Ctrl-C inside a tty `distrobox enter` running apt (dpkg phase) or pacman (transaction) does NOT yield exit 130; school-distrobox-setup run_step can't detect the interrupt from the exit code
metadata:
  type: project
---

`distrobox enter` on a tty puts the host terminal in raw mode, so ^C reaches only the process in the container and the host script never gets SIGINT. Whether the step then ends with 130 depends on the tool inside:
- apt-get: during the dpkg phase it installs its own SigINT handler (apt-pkg/deb/dpkgpm.cc, `SigINTStop`), finishes the current dpkg call and exits 100.
- pacman: `soft_interrupt_handler` returns without exiting while a transaction is active (it calls alpm_trans_interrupt), so pacman exits 1. Outside a transaction it `_Exit(130)`.
So a "abort on 130/143" check in school.nix `run_step` misses Ctrl-C during most of an install. Found in the round-2 probe on 2026-12-17.

**How to apply:** when reviewing interrupt handling of school-distrobox-setup or any wrapper around a tty `distrobox enter`, do not assume exit code 130. The harness is at /tmp/claude-1000/s/559868784133/scratchpad/r2 (extract.py renders the scripts from school.nix with stubbed pkgs), but that path may be gone.
