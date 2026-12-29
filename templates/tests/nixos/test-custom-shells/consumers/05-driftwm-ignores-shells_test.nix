{ nix-tests }:
let
  H = import ../shared/eval-scenario.nix;
  cfg = H.getConfig ./13-driftwm-noctalia;
  hm = H.getHm cfg;
in
nix-tests.runTests {
  "C13: driftwm with noctalia enabled for every other WM" = helpers: {
    "no failing assertions" = helpers.isTrue (H.allAssertionsPass cfg);
    "swayosd-server present for driftwm only" =
      helpers.isTrue (hm.systemd.user.services.swayosd-server.Unit.ConditionEnvironment == [ "|XDG_CURRENT_DESKTOP=driftwm" ]);
    "swaync bound to driftwm.service only" =
      helpers.isTrue (hm.services.swaync.enable && hm.systemd.user.services.swaync.Unit.PartOf == [ "driftwm.service" ]);
    "hypridle bound to driftwm.service only" =
      helpers.isTrue (hm.services.hypridle.enable && hm.systemd.user.services.hypridle.Unit.PartOf == [ "driftwm.service" ]);
  };
}
