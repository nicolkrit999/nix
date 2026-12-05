let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  inherit (flake.inputs.nixpkgs) lib;
  fx = import ../../lib/fixture-host.nix flake;

  check = cond: detail: if cond then "ok" else "FAIL: ${detail}";
  twin = modules: (fx.mkNixos modules).config;
  gaming = args: { myconfig.krit.programs.gaming = { enable = true; } // args; };
  nvidiaDriver = { services.xserver.videoDrivers = [ "nvidia" ]; hardware.nvidia.open = false; };

  gamingFailing = c: lib.filter (x: !x.assertion && lib.hasInfix "krit.programs.gaming" x.message) c.assertions;
  failingWith = needle: c: lib.filter (x: lib.hasInfix needle x.message) (gamingFailing c);
  n = c: toString (lib.length (gamingFailing c));

  noGpu = twin [ (gaming { }) ];
  amd = twin [ (gaming { gpu = "amd"; }) ];
  amdLact = twin [ (gaming { gpu = "amd"; amdLact = true; }) ];
  intelLact = twin [ (gaming { gpu = "intel"; amdLact = true; }) ];
  nvidiaBare = twin [ (gaming { gpu = "nvidia"; }) ];
  nvidiaDrv = twin [ (gaming { gpu = "nvidia"; }) nvidiaDriver ];
  off = twin [{ myconfig.krit.programs.gaming.enable = false; }];
  offLact = twin [{ myconfig.krit.programs.gaming = { enable = false; amdLact = true; gpu = null; }; }];
in
{
  check-enabled-without-gpu-fails = check
    (lib.length (failingWith "krit.programs.gaming.gpu is not set" noGpu) == 1)
    "enable=true with gpu unset must raise the gpu assertion once, failing gaming assertions: ${n noGpu}";
  check-enabled-amd-passes = check (gamingFailing amd == [ ])
    "enable=true gpu=amd fails ${n amd} gaming assertion(s)";
  check-amd-lact-passes = check (gamingFailing amdLact == [ ])
    "gpu=amd amdLact=true fails ${n amdLact} gaming assertion(s)";
  check-lact-on-intel-fails = check
    (lib.length (failingWith "amdLact needs" intelLact) == 1)
    "gpu=intel amdLact=true must raise the amdLact assertion once, failing gaming assertions: ${n intelLact}";
  check-nvidia-without-driver-fails = check
    (lib.length (failingWith "NVIDIA driver" nvidiaBare) == 1)
    "gpu=nvidia without videoDrivers nvidia must raise the driver assertion once, failing gaming assertions: ${n nvidiaBare}";
  check-nvidia-with-driver-passes = check (gamingFailing nvidiaDrv == [ ])
    "gpu=nvidia with videoDrivers nvidia fails ${n nvidiaDrv} gaming assertion(s)";
  check-disabled-without-gpu-silent = check (gamingFailing off == [ ])
    "enable=false must not fire gaming assertions, got ${n off}";
  check-disabled-ignores-lact-and-gpu = check (gamingFailing offLact == [ ])
    "enable=false with amdLact and gpu unset must not fire gaming assertions, got ${n offLact}";
  check-control-each-failure-is-its-own-assertion = check
    (lib.length (lib.unique (map (x: x.message) (gamingFailing noGpu ++ gamingFailing intelLact ++ gamingFailing nvidiaBare))) == 3)
    "the gpu, amdLact and nvidia failures are not three distinct gaming assertions";
}
