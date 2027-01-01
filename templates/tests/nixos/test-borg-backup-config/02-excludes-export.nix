let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  fixtures = import ./fixtures.nix flake;
  excludes = key: fixtures.${key}.config.services.borgmatic.configurations."${key}-data".exclude_patterns;
in
{
  desktop = excludes "desktop";
  laptop = excludes "laptop";
}
