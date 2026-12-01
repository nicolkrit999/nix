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
      craftBundle = name: version: hash: rec {
        appId = "ai.storyteller.${name}";
        sha256 = hash;
        bundle = "${pkgs.fetchurl {
          url = "https://github.com/storytold/${name}/releases/download/v${version}/${name}-${version}-linux-x86_64.flatpak";
          inherit sha256;
        }}";
      };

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
        "cadcraft"
        "craft-anything"
        "deckcraft"
        "designcraft"
        "effectcraft"
        "figcraft"
        "filmcraft"
        "gridcraft"
        "lightcraft"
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
          (craftBundle "cadcraft" "0.21.0" "sha256-JETc81yMxEDYcjdY2HkyZI4tXlmUj1WQhxDu2b9mjzo=") # CAD / DXF drawing editor
          (craftBundle "craft-anything" "0.6.1" "sha256-1gMrHCUr0rMTItSqnmHsLmAPWkGRi78BualrdMqt1yI=") # Understand how any software works, and craft your own
          (craftBundle "deckcraft" "0.20.0" "sha256-k5BrzfJCRyqHROih6I6OljpFRc97LFMqHRrNIpEugpc=") # PowerPoint-like presentations
          (craftBundle "designcraft" "0.22.0" "sha256-qny6qVnwPWGWec7UUmbJ8WFQiPhmoDjqIX8rcOOR71g=") # InDesign-like page layout (magazines, books, print)
          (craftBundle "effectcraft" "0.26.0" "sha256-kGSemSsGTLXAZ4VdrMsZ86PYMuOkM1v0NEHPrjDjDnA=") # After Effects-like motion graphics / VFX compositor
          (craftBundle "figcraft" "0.19.0" "sha256-XeXD0YtNROPpJABJqVrRAptaZQCItNDwRJ6hv2Wjh/Y=") # Figma-like UI design
          (craftBundle "filmcraft" "0.21.0" "sha256-fB1KmfFRI64FgvwNo8RiuwzUex4B4J5Sq2s40emvTYQ=") # Premiere-like video editor
          (craftBundle "gridcraft" "0.20.0" "sha256-Yij5PYRS8tUvo0HQXIV0euFtWZfIMood0dBdvfAo/4w=") # Excel-like spreadsheet
          (craftBundle "lightcraft" "0.22.0" "sha256-pLUKwOrCl4Rn9TPhM1/SlXrt3uNx58lPl0YbKGmu17I=") # Lightroom-like photo editor
          (craftBundle "pdfcraft" "0.23.1" "sha256-UKxtGUyxX1AwcbQYqTKWydv8nwzA3K5jBTDp1UfaRoE=") # Acrobat-like PDF editor
          (craftBundle "photocraft" "0.23.1" "sha256-XJ3rWPB71U8yOl2YW+0pW0xbFXieAmUeLyA9Xo7yEaU=") # Photoshop-like image editor
          (craftBundle "soundcraft" "0.21.0" "sha256-N9rPyLVJlooRP4sxDRUCI9kjNGhzZn/QnzyVOCpya1M=") # Audio editor / DAW-like
          (craftBundle "texturecraft" "0.6.1" "sha256-mZYX2fytRWmpB+KNFUiV2rJgMg06qYy3WqAMRMyH0go=") # 3D texture painting
          (craftBundle "vectorcraft" "0.25.1" "sha256-wktyYWDyIXQzkg8+Fkuo8/TknbkfGTto1Pb753tYeRg=") # Illustrator-like vector editor
          (craftBundle "wordcraft" "0.19.1" "sha256-ec48oixafPAa8p+HaZJTK/xVZJSs6ZDVpCSjIzLEbmw=") # Word-like word processor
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
          "org.ladybird.Ladybird".Context.filesystems = [ "xdg-download" ]; # Open/save in Downloads by path
        }
        // craftOverrides; # storytold Craft apps: see craftExtra / craftOverride above
      };
    };
}
