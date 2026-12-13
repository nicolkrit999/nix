{ delib
, inputs
, pkgs
, ...
}:
delib.module {
  name = "krit.services.flatpak-common";
  options = delib.singleEnableOption false;

  nixos.always = {
    imports = [ inputs.nix-flatpak.nixosModules.nix-flatpak ];
  };

  nixos.ifEnabled =
    { myconfig, ... }:
    let
      tz = myconfig.constants.timeZone;

      # nix-flatpak passes `bundle` to `flatpak install --bundle`, which needs a local file:
      # fetchurl downloads it (and enforces the hash); sha256 also triggers the reinstall on change.
      flatpakBundle = appId: url: hash: rec {
        inherit appId;
        sha256 = hash;
        bundle = "${pkgs.fetchurl { inherit url sha256; }}";
      };
      craftBundle =
        name: version: hash:
        flatpakBundle "ai.storyteller.${name}"
          "https://github.com/storytold/${name}/releases/download/v${version}/${name}-${version}-linux-x86_64.flatpak"
          hash;

      # Ladybird publishes its own flatpak repo (not on Flathub). The repo's GPG key is the base64 `GPGKey=`
      # line of the official .flatpakref; it is decoded here and the build fails unless it has the fingerprint
      # published at https://ladybird.org/download/. A key rotation upstream fails the build (re-check the
      # fingerprint, then bump the hash).
      ladybirdFingerprint = "9436EDD8A32302AD5B9BC80FD941A9B53C448496";
      ladybirdKey =
        pkgs.runCommand "ladybird-flatpak-repo.gpg"
          {
            ref = pkgs.fetchurl {
              url = "https://flatpak.ladybird.org/ladybird.flatpakref";
              hash = "sha256-eGTNkChLz2aQDE2x/zOisgmt9vIbCx8nhb+r/it924c=";
            };
            nativeBuildInputs = [ pkgs.gnupg ];
          }
          ''
            export GNUPGHOME="$(mktemp -d)" # gpg needs a writable homedir even for --show-keys
            sed -n 's/^GPGKey=//p' "$ref" | base64 -d > "$out"
            gpg --show-keys --with-colons "$out" | grep -q '^fpr:::::::::${ladybirdFingerprint}:' \
              || { echo "Ladybird flatpak key fingerprint mismatch" >&2; exit 1; }
          '';

      craftNames = [
        "anicraft"
        "cadcraft"
        "craft-anything"
        "deckcraft"
        "designcraft"
        "effectcraft"
        "figcraft"
        "filmcraft"
        "gridcraft"
        "lightcraft"
        "materialcraft"
        "pdfcraft"
        "photocraft"
        "soundcraft"
        "texturecraft"
        "vectorcraft"
        "wordcraft"
      ];

      # Hardening applied to every Craft app on top of the bundle's own finish-args (audited from the pinned bundles):
      # - org.freedesktop.Flatpak talk-name is a sandbox escape (flatpak-spawn --host); the bundles use it only for the
      #   built-in self-updater / version launcher, which fights the Nix-pinned versions anyway, so it is revoked together
      #   with the launcher's read-only versions dir.
      # - network is dropped unless the app needs it (the offline editors only use it for the update check).
      craftExtra = {
        # Understand how any software works: online service, keeps network
        craft-anything.network = true;
        # Premiere-like: bundle grants home + /media + /mnt; media dirs + /run/media (USB/cards, from the bundle) are enough
        filmcraft.filesystems = [
          "!home"
          "!/media"
          "!/mnt"
          "xdg-videos"
          "xdg-pictures"
          "xdg-music"
          "xdg-download"
        ];
        vectorcraft.filesystems = [ "home" ]; # Linked images next to the document + default export folder ($HOME/Desktop)
        photocraft.filesystems = [ "xdg-download" ]; # Open/save in Downloads by path (bundle grants only Pictures/Documents)
        lightcraft.filesystems = [ "/run/media" ]; # Import from cards/USB drives (scans /run/media/$USER)
        gridcraft.filesystems = [ "xdg-pictures:ro" ]; # Insert Picture by typed path
        # Stamps/signing dates use chrono::Local; /etc/localtime isn't visible in Flatpak, so it would fall back to UTC
        pdfcraft.environment.TZ = tz;
      };
      craftOverride =
        { network ? false
        , filesystems ? [ ]
        , environment ? { }
        ,
        }:
        {
          Context = {
            filesystems = [ "!xdg-data/ArtCraft/versions" ] ++ filesystems;
          }
          // pkgs.lib.optionalAttrs (!network) { shared = [ "!network" ]; };
          "Session Bus Policy"."org.freedesktop.Flatpak" = "none";
        }
        // pkgs.lib.optionalAttrs (environment != { }) { Environment = environment; };
      craftOverrides = builtins.listToAttrs (
        map
          (n: {
            name = "ai.storyteller.${n}";
            value = craftOverride (craftExtra.${n} or { });
          })
          craftNames
      );
    in
    {
      assertions = [
        {
          assertion = pkgs.stdenv.hostPlatform.isx86_64;
          message = "krit.services.flatpak-common: the Craft bundles are linux-x86_64 only";
        }
      ];

      services.flatpak = {
        enable = true;
        packages = [
          "co.logonoff.awakeonlan" # AwakeOnLan, a tool to wake up computers on the network

          "com.github.tchx84.Flatseal" # Flatseal, a permissions manager for Flatpak applications
          "com.github.unrud.VideoDownloader" # Video Downloader, a tool for downloading videos from various platforms

          "io.github.iionel.Visu" # Algorithm visualizer
          "io.github.lluciocc.Vish" # Gui bash script editor
          "io.github.shonebinu.Brief" # Brief, command lines cheatsheet application
          "io.github.tobagin.karere" # Karere, WhatsApp Web client (multi-account, hardware-accelerated video)

          # Ladybird browser, from its own signed repo (remote "ladybird" below)
          {
            appId = "org.ladybird.Ladybird";
            origin = "ladybird";
          }

          "lol.siembra.tuxtypeplus" # Typing test games
          "me.iepure.devtoolbox" # DevToolbox, a collection of tools for developers

          # storytold "Craft" apps (github.com/storytold/<name>): not on Flathub, installed from the
          # release's linux-x86_64 .flatpak bundle (runtime comes from the flathub remote). update.auto does
          # not touch bundles - to update, bump the version and hash (hash = release SHA256SUMS.txt in SRI form).
          (craftBundle "anicraft" "0.3.0" "sha256-BmasE6LxRxYwZav/K3PcvFkLiyLXAVLXL32D/T0AYLo=") # 2D animation editor
          (craftBundle "cadcraft" "0.21.0" "sha256-JETc81yMxEDYcjdY2HkyZI4tXlmUj1WQhxDu2b9mjzo=") # CAD / DXF drawing editor
          (craftBundle "craft-anything" "0.7.0" "sha256-hggPrZ96LdCk0NpWLTm99/M+PIRdnhROHzg963wq4p0=") # Understand how any software works, and craft your own
          (craftBundle "deckcraft" "0.20.0" "sha256-k5BrzfJCRyqHROih6I6OljpFRc97LFMqHRrNIpEugpc=") # PowerPoint-like presentations
          (craftBundle "designcraft" "0.22.0" "sha256-qny6qVnwPWGWec7UUmbJ8WFQiPhmoDjqIX8rcOOR71g=") # InDesign-like page layout (magazines, books, print)
          (craftBundle "effectcraft" "0.26.0" "sha256-kGSemSsGTLXAZ4VdrMsZ86PYMuOkM1v0NEHPrjDjDnA=") # After Effects-like motion graphics / VFX compositor
          (craftBundle "figcraft" "0.20.0" "sha256-u/M5c/SBtPfBswFQwWwgTolfDyrzl0e9WZFmbwwqksI=") # Figma-like UI design
          (craftBundle "filmcraft" "0.21.1" "sha256-MkqIxe92pYnSc984lo34+BwnRVjZP1BgQ5FAzkfBXwc=") # Premiere-like video editor
          (craftBundle "gridcraft" "0.20.0" "sha256-Yij5PYRS8tUvo0HQXIV0euFtWZfIMood0dBdvfAo/4w=") # Excel-like spreadsheet
          (craftBundle "lightcraft" "0.22.0" "sha256-pLUKwOrCl4Rn9TPhM1/SlXrt3uNx58lPl0YbKGmu17I=") # Lightroom-like photo editor
          (craftBundle "materialcraft" "0.5.0" "sha256-wPairZxIfgpwI+vbnUioox6Km2yqiAA1AM3gEeO82vs=") # Node-based material designer
          # MailCraft (ZIDAN44/mailcraft): community app, NOT made by the Craft team; standalone bundle, no launcher needed
          (flatpakBundle "io.github.zidan44.MailCraft" "https://github.com/ZIDAN44/mailcraft/releases/download/v0.45.0/mailcraft-0.45.0-linux-x86_64.flatpak" "sha256-Tz8Injhs2G61j14fyFoOoW59WSZ0YC8E4ZHoDlOWoXA=") # Mail / calendar / contacts client (Outlook-like)
          # NoteCraft (AlienTechSoftware/notecraft): community app, NOT made by the Craft team; own appId, no launcher.
          # Bundle is already tight (no network, no Flatpak talk-name, only xdg-documents = default ~/Documents/NoteCraft); the only override
          # forces X11 for the clipboard (see overrides below).
          (flatpakBundle "com.alientechsoftware.notecraft" "https://github.com/AlienTechSoftware/notecraft/releases/download/v0.0.34/notecraft-0.0.34-linux-x86_64.flatpak" "sha256-GG2m1C/ah/kKEBbdCDM8lBQp0qS1xdTG5uaWkD1D5JA=") # OneNote-like notebooks as plain local files
          (craftBundle "pdfcraft" "0.23.2" "sha256-yp3vkyew6iR2Cuwq8G2rKXsni8JFytQwJutLKkdqZHU=") # Acrobat-like PDF editor
          (craftBundle "photocraft" "0.24.6" "sha256-ZkpD/1r1rguJdk+n2U5nULEpcJAZRvvP4TFTGZj1GY0=") # Photoshop-like image editor
          (craftBundle "soundcraft" "0.21.0" "sha256-N9rPyLVJlooRP4sxDRUCI9kjNGhzZn/QnzyVOCpya1M=") # Audio editor / DAW-like
          (craftBundle "texturecraft" "0.7.3" "sha256-2N2pCGcOThTS4q6IjbbQmMbLBCbZyYS0CmaVjud6SCw=") # 3D texture painting
          (craftBundle "vectorcraft" "0.25.3" "sha256-dFa0Z5x44At2Wo5JMvE4rZmqC6u4ry5PIwpEhVnxChk=") # Illustrator-like vector editor
          (craftBundle "wordcraft" "0.21.0" "sha256-MzpQx93/DY23bQwO8rkAHaH6IpbzqOHtHSfwLEDWE8A=") # Word-like word processor
        ];
        remotes = [
          {
            name = "flathub";
            location = "https://dl.flathub.org/repo/flathub.flatpakrepo";
          }
          {
            name = "ladybird";
            location = "https://flatpak.ladybird.org/repo/";
            gpg-import = "${ladybirdKey}";
          }
        ];
        update.auto = {
          enable = true;
          onCalendar = "weekly";
        };

        overrides = {
          "com.github.unrud.VideoDownloader".Context.filesystems = [ "xdg-download" ]; # Save downloaded videos
          "me.iepure.devtoolbox".Context.filesystems = [ "home" ]; # Open/save files for conversion tools
          "io.github.tobagin.karere".Context.filesystems = [ "home" ]; # Send attachments from any folder (bundle grants only Downloads)
          "org.ladybird.Ladybird".Context.filesystems = [ "xdg-download" ]; # Open/save in Downloads by path
        }
        // craftOverrides
        // {
          # Community app, same hardening; network stays (IMAP/SMTP/OAuth). The bundle's own grants (Downloads, Secret
          # Service, read-only home, Documents/MailCraft Files) are kept on purpose.
          "io.github.zidan44.MailCraft" = craftOverride { network = true; };
          # TEMPORARY WORKAROUND (memory: project_notecraft_x11_clipboard_workaround): the app's clipboard crate only reaches X11, so as a
          # Wayland window it fails ("X11 server connection timed out", then an empty clipboard: Xwayland only mirrors the Wayland
          # selection while an X11 window has focus). Running it as an X11 client (Xwayland) makes copy/paste work both ways.
          "com.alientechsoftware.notecraft".Context.sockets = [ "x11" "!wayland" ];
        }; # storytold Craft apps: see craftExtra / craftOverride above
      };
    };
}
