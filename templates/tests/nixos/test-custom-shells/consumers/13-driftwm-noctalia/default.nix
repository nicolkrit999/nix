import ../../shared/mk-fake-host.nix {
  name = "test-consumers-driftwm-noctalia";
  wm = { driftwm = true; };
  shells.noctalia = { enable = true; enableOnHyprland = true; enableOnNiri = true; enableOnMango = true; };
}
