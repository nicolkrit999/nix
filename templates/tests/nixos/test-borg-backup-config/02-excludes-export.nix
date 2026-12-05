let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  excludes = host: conf: flake.nixosConfigurations.${host}.config.services.borgmatic.configurations.${conf}.exclude_patterns;
in
{
  desktop = excludes "nixos-desktop" "desktop-data";
  laptop = excludes "nixos-laptop" "laptop-data";
}
