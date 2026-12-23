---
name: distrobox-ctrlc-exit-codes
description: Ctrl-C inside a tty `distrobox enter` running apt (dpkg phase) or pacman (transaction) does NOT yield exit 130; school-distrobox-setup therefore runs steps headless (stdin /dev/null) with an INT trap
metadata:
  type: project
---

`distrobox enter` on a tty puts the host terminal in raw mode, so ^C reaches only the process in the container and the host script never gets SIGINT. Whether the step then ends with 130 depends on the tool inside:
- apt-get: during the dpkg phase it installs its own SigINT handler (apt-pkg/deb/dpkgpm.cc, `SigINTStop`), finishes the current dpkg call and exits 100.
- pacman: `soft_interrupt_handler` returns without exiting while a transaction is active (it calls alpm_trans_interrupt), so pacman exits 1. Outside a transaction it `_Exit(130)`.
So an "abort on 130/143" check alone misses Ctrl-C during most of an install. Found in the round-2 probe on 2026-12-17.
Fixed in `users/krit/nixos/specializations/school.nix` (`run_step`): steps run with stdin from /dev/null, so distrobox runs headless (no raw mode), ^C reaches the host script and its `trap 'exit 130' INT` aborts once the step returns; the 130/143 exit-code check is only an extra.

**How to apply:** when reviewing interrupt handling of any wrapper around a tty `distrobox enter`, do not assume exit code 130; keep stdin off the tty and trap INT in the host script.
