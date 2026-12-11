{ delib, inputs, pkgs, ... }:
let
  src = inputs.concord;
  # Remove when upstream concord nix/package.nix uses stdenv.hostPlatform.isLinux
  # (stdenv.isLinux triggers a deprecation eval warning). Throws once the pattern is gone.
  original = builtins.readFile "${src}/nix/package.nix";
  patchedText = builtins.replaceStrings [ "stdenv.isLinux" ] [ "stdenv.hostPlatform.isLinux" ] original;
  patchedFile =
    if patchedText == original
    then throw "concord: stdenv.isLinux no longer in nix/package.nix, drop the workaround in modules/nixos/programs/concord.nix"
    else builtins.toFile "concord-package.nix" patchedText;
  rustPkgs = pkgs.extend (import inputs.concord.inputs.rust-overlay);
  craneLib = (inputs.concord.inputs.crane.mkLib rustPkgs).overrideToolchain
    rustPkgs.rust-bin.stable."1.99.0".default;
  cargoToml = builtins.fromTOML (builtins.readFile "${src}/Cargo.toml");
  concord = pkgs.callPackage patchedFile {
    inherit craneLib;
    pname = cargoToml.package.name;
    version = cargoToml.package.version;
    description = cargoToml.package.description;
    homepage = cargoToml.package.homepage;
    src = craneLib.cleanCargoSource src;
  };
in
delib.module {
  name = "programs.concord";
  options = delib.singleEnableOption false;

  nixos.ifEnabled = {
    environment.systemPackages = [ concord ];
  };
}
