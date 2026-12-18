---
name: discord-safestorage-token
description: Official Discord desktop uses Electron safeStorage for its token (dQw4w9WgXcQ: prefix in Local Storage); password-store switch can log out; cookies plaintext in observed profile
metadata:
  type: reference
---

Official Discord (nixpkgs `discord`, 1.0.161 at research time) calls `safeStorage.encryptString`/`decryptString` via IPC in `~/.config/discord/1.0.161/modules/discord_desktop_core/core.asar`. The token is read from Local Storage: encrypted tokens carry a `dQw4w9WgXcQ:` prefix and are decrypted with safeStorage; on decrypt failure it logs "Token decryption failed" and falls back to a plaintext match.

**Why:** the safeStorage key lives in the keyring selected by `--password-store`. Changing the backend (no flag -> basic/kwallet, or flag -> gnome-libsecret) makes decrypt fail, so the login is lost.

**How to apply:** pin discord with `commandLineArgs` (repo: `discord = prev.discord.override { commandLineArgs = flag; }` in modules/nixos/toplevel/libsecret-pinning.nix; the package is built by `programs.discord`/Nixcord, which concatenates its flags onto it). Borg (borg-backup-desktop.nix) currently DOES exclude `~/.config/discord/Local Storage` (plus IndexedDB, logs, Crashpad, Cache, DawnGraphiteCache, discord_asset_cache, Service Worker), so a restore needs a fresh Discord login; `Cookies` is not excluded.

Also: the observed profile had 0 `dQw4w9WgXcQ:` markers and Cookies with plaintext `value` (encrypted_value empty), no `os_crypt` key in Local State. Unexplained, so do not assume Chromium v10/v11 cookie encryption. See [[secret-service-single-provider]] (repo doc) for the flag mechanism.
