{ delib, lib, moduleSystem, ... }:
let
  # libmediainfo < 26.12 does not compile with libzen 0.4.42 (NixOS/nixpkgs#609797)
  overlays = [
    (_final: prev: {
      libmediainfo =
        if lib.versionOlder prev.libmediainfo.version "26.12"
        then
          prev.libmediainfo.overrideAttrs
            (old: {
              postPatch = old.postPatch + ''
                substituteInPlace ../../../Source/MediaInfo/Video/File_Ffv1.cpp ../../../Source/MediaInfo/File__Analyze.cpp \
                  --replace-fail 'BS->BufferUnderRun' 'BS->BufferUnderRun()'
              '';
            })
        else prev.libmediainfo;
    })
  ];
in
delib.module {
  name = "libmediainfo-fix";

  nixos.always.nixpkgs.overlays = overlays;
  darwin.always.nixpkgs.overlays = overlays;
  home.always = lib.optionalAttrs (moduleSystem == "home") {
    nixpkgs.overlays = overlays;
  };
}
