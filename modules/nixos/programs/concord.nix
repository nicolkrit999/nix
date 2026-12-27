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
  baseCraneLib = (inputs.concord.inputs.crane.mkLib rustPkgs).overrideToolchain
    rustPkgs.rust-bin.stable."1.99.0".default;
  # Without a hash crane clones concord's git dependency (with its large
  # submodules) during EVALUATION. With one it is a fixed-output fetch at build
  # time, which caches can substitute. The key is the `source` line of Cargo.lock:
  # after an upstream bump it stops matching, crane warns "No output hash
  # provided" and clones at evaluation again until key and hash are updated.
  craneLib = baseCraneLib // {
    vendorCargoDeps = args: baseCraneLib.vendorCargoDeps (args // {
      outputHashes = {
        "git+https://github.com/goyox86/thorvg-rs.git?rev=3be85be774d23840a9b6565d8de9575846d95ab8#3be85be774d23840a9b6565d8de9575846d95ab8" =
          "sha256-3Mw7Mo+WST5Qc9ftjX62psMkumCb/AznQFIYZ3hRWwY=";
      };
    });
  };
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
