let
  load =
    moduleSystem:
    ((import ../../../../users/krit/common/programs/cli-programs/direnv.nix {
      delib = {
        module = x: x;
        singleEnableOption = _: null;
      };
      inherit moduleSystem;
    }).home.ifEnabled
      {
        myconfig.constants = {
          user = "fixtureuser";
          flakeDir = "fixture-flake";
        };
      }
    ).programs.direnv.stdlib;
in
{
  nixos = load "nixos";
  darwin = load "darwin";
}
