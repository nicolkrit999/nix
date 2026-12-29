{ delib
, inputs
, lib
, moduleSystem
, ...
}:
delib.module {
  name = "programs.driftwm";
  options = delib.singleEnableOption false;

  nixos.always = { ... }: {
    imports = [
      inputs.driftwm.nixosModules.default
    ];
    home-manager.sharedModules = [
      inputs.driftwm.homeModules.default
    ];
  };

  home.always = _: lib.optionalAttrs (moduleSystem == "home") {
    imports = [
      inputs.driftwm.homeModules.default
    ];
  };

  nixos.ifEnabled.programs.driftwm.enable = true;
}
