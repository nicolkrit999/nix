---
name: input-glibc-vs-opengl-driver
description: GUI app from a flake input with its own (older) nixpkgs can't dlopen the system mesa from /run/opengl-driver when system glibc is newer; shows as "EGL not available" / QRhiGles2 context failure
metadata:
  type: project
---

GL apps built from flake inputs that do NOT follow our nixpkgs run with their own glibc, but libglvnd dlopens the host's mesa from /run/opengl-driver. When our nixpkgs runs ahead (2026-10-08: mesa 26.2.4 libgallium needs GLIBC_2.43, vicinae's nixpkgs had glibc 2.42), the driver load fails silently: vicinae logged `warn - EGL not available`, then `QRhiGles2: Failed to create context` -> `FATAL - Failed to initialize graphics backend for OpenGL` -> SIGABRT on first window show. The vicinae package itself was byte-identical before/after the unstable switch; only /run/opengl-driver changed.

**Why:** the failure looks like a GPU/Wayland/Qt bug but is an ABI mismatch between the process's glibc and the driver's.

**How to apply:** compare `ldd <bin> | grep libc.so` with `ldd /run/opengl-driver/lib/libgallium-*.so` / `objdump -T ... | grep GLIBC_2.4`. Fix = `inputs.nixpkgs.follows = "nixpkgs"` on that input (loses the upstream cachix hit; builds locally). Every GUI input in flake.nix now has `inputs.nixpkgs.follows = "nixpkgs"` (vicinae, vicinae-extensions, walker, elephant, nix-alien, tgt; zapfast now comes from nixpkgs); a NEW input added without follows will hit this again.

**2nd instance, 2026-11-05: zapfast (egui/glutin, Rust).** Symptom differs: `NoGlutinConfigs ... NotSupported("provided display handle is not supported")` on Wayland, `BadConfig` on X11 - glutin sees no EGL platform extensions because libglvnd loaded no vendor. Wrapper LD_LIBRARY_PATH was fine; clean `env -i` failed identically (not the devshell). Discriminator: `LD_DEBUG=libs <wrapper> 2>&1 | grep 'calling init:.*libc.so'` shows the app's glibc (2.42) vs mesa RUNPATH glibc (2.44). NOT a discriminator: libglvnd `symbol lookup error: undefined symbol: eglBindWaylandDisplayWL` lines - those are normal dlsym probing and also appear in the working build. Fix: `inputs.nixpkgs.follows` (input had no follows at all).

**Follow-up trap (C++ inputs):** a follows can create a libstdc++ split when an upstream package hardpins a `gccNStdenv` (vicinae once failed to link with `GLIBCXX_3.4.36` undefined because upstream pinned gcc15Stdenv while a sub-input used plain stdenv = gcc 16). The local `gcc15Stdenv = pkgs.stdenv` override was removed from modules/nixos/programs/vicinae.nix (no longer needed); if the symptom returns, check for a hardpinned gccNStdenv in the input first.
