{ delib, pkgs, ... }:
delib.module {
  name = "services.localsend";
  options = delib.singleEnableOption false;

  nixos.ifEnabled.programs.localsend = {
    enable = true;
    # Temporary: nixpkgs#597053 (quoted LD_LIBRARY_PATH in dart-fixup-hook); drop once it is in the locked nixpkgs.
    package = pkgs.localsend.overrideAttrs {
      runtimeDependencies = [ ];
      extraWrapProgramArgs = [
        "--prefix"
        "LD_LIBRARY_PATH"
        ":"
        "${placeholder "out"}/app/localsend/lib"
        "--suffix"
        "LD_LIBRARY_PATH"
        ":"
        "${pkgs.zlib}/lib"
      ];
    };
  };
}
