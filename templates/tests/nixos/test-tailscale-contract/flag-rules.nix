{ lib }:
rec {
  flagName = f: lib.head (lib.splitString "=" (lib.removePrefix "-" (lib.removePrefix "-" f)));
  flagVal = f: let parts = lib.splitString "=" f; in if lib.length parts < 2 then null else lib.concatStringsSep "=" (lib.tail parts);
  falsy = v: builtins.elem v [ "0" "f" "F" "false" "FALSE" "False" ];
  dnsOff = flags: lib.filter (f: flagName f == "accept-dns" && flagVal f != null && falsy (flagVal f)) flags;
  routesOn = flags: lib.filter (f: flagName f == "accept-routes" && !(flagVal f != null && falsy (flagVal f))) flags;
  allFlags = c: c.services.tailscale.extraUpFlags ++ c.services.tailscale.extraSetFlags;
}
