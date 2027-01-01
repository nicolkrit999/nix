let
  host = builtins.getEnv "HOST_UNDER_TEST";
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  lib = flake.inputs.nixpkgs.lib;
  cfg = flake.nixosConfigurations.${host}.config;

  inherit (import ./flag-rules.nix { inherit lib; }) dnsOff routesOn allFlags;

  has = x: xs: builtins.elem x xs;
  when = on: cond: detail: if !on then "off" else if cond then "ok" else "FAIL: ${detail}";

  specs = lib.mapAttrs (_: s: s.configuration.config or s.configuration) cfg.specialisation;
  configs = { base = cfg; } // specs;

  on = c: c.services.tailscale.enable;
  wrapped = c: on c && (c.myconfig.services.tailscale.enable or false);
  anyOn = lib.any on (lib.attrValues configs);
  bad = pred: builtins.attrNames (lib.filterAttrs (_: pred) configs);
  flagsBad = detector: lib.concatMap (c: if on c then detector (allFlags c) else [ ]) (lib.attrValues configs);
  operators = lib.filter (lib.hasPrefix "--operator=");
  operatorOk = c:
    has "--operator=${c.myconfig.constants.user}" c.services.tailscale.extraSetFlags
    && operators c.services.tailscale.extraSetFlags == operators c.services.tailscale.extraUpFlags;

  school = specs.school or null;
  schoolOn = school != null && on school;
  exitOff = school.systemd.services.tailscale-school-exit-node-off or null;
  script = exitOff.script or "";
  type = exitOff.serviceConfig.Type or "unset";
  deps = (exitOff.after or [ ]) ++ (exitOff.wants or [ ]);
  dangling = lib.filter (u: lib.hasSuffix ".service" u && !(school.systemd.services ? ${lib.removeSuffix ".service" u})) deps;
  num = re: let m = builtins.match re script; in if m == null then null else lib.toInt (builtins.head m);
  loops = num ".*seq 1 ([0-9]+).*";
  sleep = num ".*sleep ([0-9]+).*";
  setTimeout = num ".*timeout ([0-9]+) tailscale set.*";

  travel = specs.secure-travel or null;
  travelOn = travel != null && on cfg;
in
{
  "no-accept-dns-false" = when anyOn (flagsBad dnsOff == [ ])
    "accept-dns disabled (tailnet DNS SPOF rule): ${builtins.toJSON (flagsBad dnsOff)}";
  "no-accept-routes" = when anyOn (flagsBad routesOn == [ ])
    "accept-routes enabled (NAS advertises the home LAN): ${builtins.toJSON (flagsBad routesOn)}";
  "no-repo-autoconnect-unit" = when true (bad (c: c.systemd.services ? tailscale-autoconnect) == [ ])
    "removed repo unit tailscale-autoconnect in: ${builtins.toJSON (bad (c: c.systemd.services ? tailscale-autoconnect))}";
  "operator-flags-follow-user" = when (lib.any wrapped (lib.attrValues configs)) (bad (c: wrapped c && !(operatorOk c)) == [ ])
    "set/up --operator flags missing, differing or not constants.user in: ${builtins.toJSON (bad (c: wrapped c && !(operatorOk c)))}";
  "firewall-trusted-iface-and-loose-rpfilter" = when (wrapped cfg && cfg.networking.firewall.enable)
    (has "tailscale0" cfg.networking.firewall.trustedInterfaces && cfg.networking.firewall.checkReversePath == "loose")
    "trusted=${builtins.toJSON cfg.networking.firewall.trustedInterfaces} checkReversePath=${toString cfg.networking.firewall.checkReversePath}";
  "firewall-udp-port-open" = when (wrapped cfg && cfg.networking.firewall.enable && cfg.services.tailscale.openFirewall)
    (has cfg.services.tailscale.port cfg.networking.firewall.allowedUDPPorts)
    "udp ${toString cfg.services.tailscale.port} not open";
  "authkey-secret-is-wired" = when (wrapped cfg && cfg.sops.secrets ? tailscale_key)
    (cfg.services.tailscale.authKeyFile != null && cfg.systemd.services ? tailscaled-autoconnect)
    "tailscale_key secret declared but authKeyFile is null or tailscaled-autoconnect is missing";
  "school-exitoff-unit" = when schoolOn
    (exitOff != null && has "tailscaled.service" exitOff.after && !(has "tailscale-autoconnect.service" deps) && dangling == [ ]
      && has school.services.tailscale.package exitOff.path && has "multi-user.target" exitOff.wantedBy)
    "missing, or wrong ordering/path/wantedBy; dangling=${builtins.toJSON dangling}";
  "school-exitoff-prefs-edit" = when schoolOn
    (lib.hasInfix "tailscale set --exit-node=" script && !(lib.hasInfix "tailscale up" script))
    "script must clear the exit node with tailscale set, never tailscale up";
  "school-exitoff-type-exec" = when schoolOn (type == "exec") "Type=${type} (a oneshot wanted by multi-user.target blocks boot)";
  "school-exitoff-bounded" = when schoolOn
    (loops != null && sleep != null && setTimeout != null && loops <= 100 && loops * (setTimeout + sleep) <= 900 && lib.hasInfix "exit 1" script)
    "loops=${toString loops} sleep=${toString sleep} set-timeout=${toString setTimeout}, or never exits 1";
  "school-upstream-autoconnect" = when (schoolOn && cfg.systemd.services ? tailscaled-autoconnect) (school.systemd.services ? tailscaled-autoconnect)
    "school lacks upstream tailscaled-autoconnect";
  "secure-travel-tailscale-on" = when travelOn (on travel) "tailscale is the secure-travel VPN but is off";
  "secure-travel-autoconnect-allowed" = when (travelOn && cfg.systemd.services ? tailscaled-autoconnect) (travel.systemd.services ? tailscaled-autoconnect)
    "secure-travel lacks upstream tailscaled-autoconnect";
  "secure-travel-outbound-only" = when (travel != null && on travel)
    (!travel.services.tailscale.openFirewall && !(has travel.services.tailscale.port travel.networking.firewall.allowedUDPPorts)
      && !(has "tailscale0" travel.networking.firewall.trustedInterfaces))
    "openFirewall=${lib.boolToString travel.services.tailscale.openFirewall} udp=${builtins.toJSON travel.networking.firewall.allowedUDPPorts} trusted=${builtins.toJSON travel.networking.firewall.trustedInterfaces}";
}
