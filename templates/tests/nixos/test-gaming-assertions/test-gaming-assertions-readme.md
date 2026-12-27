# test-gaming-assertions

Eval-only guard for the host-safety assertions of `krit.programs.gaming` (`users/krit/nixos/programs/gaming/gaming.nix`): the module needs the host to say which GPU vendor it has, and the vendor-specific extras must be consistent with the rest of the host. A wrong combination must fail the evaluation with a readable message instead of a broken gaming setup. It does not test whether a real host enables gaming.

## Run

Via the suite runner (from the repo root): `bash templates/tests/run-tests.sh --only nixos-gaming-assertions`.

From the repo root:

```bash
bash templates/tests/nixos/test-gaming-assertions/check-nixos-gaming-assertions.sh
```

From inside the directory:

```bash
bash check-nixos-gaming-assertions.sh
```

Runtime: about 10 s local warm (one eval, no build), CI group `heavy-a` with cap 3 (`test.conf`).

## How it works

`01-scenario-gaming-assertions.nix` builds fresh `template-host-minimal` fixtures (`lib/fixture-host.nix`), each setting only `myconfig.krit.programs.gaming` (plus `services.xserver.videoDrivers` and `hardware.nvidia.open` for the nvidia pass case, so the nixpkgs nvidia assertions can evaluate) and reads `config.assertions`. Only the assertions whose message mentions `krit.programs.gaming` are considered; nothing is built. The script runs `nix eval --json --impure` once and prints one PASS/FAIL line per check.

Controls: every "passes" scenario has a failing twin that differs in one option (gpu unset, `amdLact` on intel, nvidia without the driver), and the three failures must be three distinct assertions, so the filters cannot match nothing or the same message.

## Checks

| Check | Expected |
|-------|----------|
| `check-enabled-without-gpu-fails` | enable with `gpu` unset raises exactly one gaming assertion, whose message says `krit.programs.gaming.gpu is not set` |
| `check-enabled-amd-passes` | enable with `gpu = "amd"` raises no gaming assertion |
| `check-amd-lact-passes` | `gpu = "amd"` with `amdLact = true` raises no gaming assertion |
| `check-lact-on-intel-fails` | `gpu = "intel"` with `amdLact = true` raises exactly one assertion (`amdLact needs ... "amd"`) |
| `check-nvidia-without-driver-fails` | `gpu = "nvidia"` without nvidia in `services.xserver.videoDrivers` raises exactly one assertion (NVIDIA driver) |
| `check-nvidia-with-driver-passes` | `gpu = "nvidia"` with nvidia in `services.xserver.videoDrivers` raises no gaming assertion |
| `check-disabled-without-gpu-silent` | enable = false with `gpu` unset raises no gaming assertion |
| `check-disabled-ignores-lact-and-gpu` | enable = false with `amdLact = true` and `gpu` unset raises no gaming assertion |
| `check-control-each-failure-is-its-own-assertion` | the three failing scenarios yield three distinct assertion messages |
