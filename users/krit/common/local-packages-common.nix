{ delib
, lib
, pkgs
, moduleSystem
, ...
}:
let
  cowask = pkgs.writeShellApplication {
    name = "cowask";
    runtimeInputs = [ pkgs.neo-cowsay ];
    bashOptions = [ ];
    text = ''
      read -rp "What should the cow say? " input
      cowsay "$input"
    '';
  };

  pipesCmd = pkgs.writeShellApplication {
    name = "pipes";
    runtimeInputs = [ pkgs.pipes ];
    bashOptions = [ ];
    text = ''
      exec pipes.sh -t "''${1:-1}"
    '';
  };

  sharedPackages = with pkgs; [
    asciinema # Record and share terminal sessions
    neo-cowsay # Cowsay reborn (ASCII art with text)
    cowask # Prompts for a message and runs cowsay
    vscode # Microsoft visual studio code IDE
  ];
in
delib.module {
  name = "krit.services.local-packages-common";
  options = delib.singleEnableOption false;

  myconfig.ifEnabled.programs.nix-alias-browser.descriptionSources = [ ./local-packages-common.nix ];

  nixos.ifEnabled =
    { myconfig, ... }:
    {
      # Ventoy: precompiled blobs, insecure pin (nixpkgs#404663); update on bump, drop when knownVulnerabilities clears
      nixpkgs.config.permittedInsecurePackages = [ "ventoy-qt5-1.1.18" ];

      # gnome-calendar and gnome-contacts keep their data in Evolution Data Server, which is only registered outside GNOME when this is on
      services.gnome.evolution-data-server.enable = true;

      # gnome-disks talks to udisks2; GNOME and Plasma enable it themselves, COSMIC and window-manager-only hosts would not
      services.udisks2.enable = true;

      users.users.${myconfig.constants.user}.packages =
        sharedPackages
        ++ (with pkgs; [
          # Desktop applications
          censor # PDF document redaction for the GNOME desktop
          czkawka # Find duplicates, empty folders, similar images etc.
          drawio # Diagramming application
          gnome-calculator # Simple calculator with scientific mode and unit conversion (`5 km in miles`)
          gnome-calendar # Calendar: .ics import/export, URL/webcal subscriptions
          gnome-contacts # Address book
          gnome-disk-utility # Partition, format and SMART (udisks2 GUI); the desktops' own disk tools are excluded
          google-chrome # Freeware web browser developed by Google
          jellyfin-desktop # Jellyfin media player client
          libreoffice-qt # Open source microsoft office alternative
          (lufus.overrideAttrs { dontCheckPythonMetadata = true; }) # A rufus clone written in py and designed to work with linux
          mission-center # System monitor (CPU/RAM/disk/network/GPU per process); the GNOME and COSMIC monitors are excluded, Plasma's cannot be
          pear-desktop # YouTube Music desktop client (Electron; adblock, media keys, scrobbling plugins)
          proton-pass # Password manager by Proton
          proton-pass-cli # Command-line interface for managing your Proton Pass vaults, items, and secrets
          qdirstat # Disk usage analyzer: folders sorted by size, with a treemap
          saber # Cross-platform open-source app built for handwriting
          shortwave # Find and listen to internet radio stations
          tor-browser # Privacy-focused web browser
          ventoy-full-qt # New Bootable USB Solution with GUI support

          # CLI utilities
          gallery-dl # Command-line program to download image-galleries and -collections from several image hosting sites
          tealdeer # Fast implementation of tldr (simplified man pages)

          # Coding
          zeal # Offline documentation browser

          # Fun
          pipes # Terminal pipes animation
          pipesCmd # `pipes N`: pipes.sh with theme N (default 1)
        ]);
    };

  home.ifEnabled = {
    home.shellAliases = {
      cowask = "${cowask}/bin/cowask"; # Prompt for a message and run cowsay
    }
    // lib.optionalAttrs (moduleSystem != "darwin") {
      pipes = "${pipesCmd}/bin/pipes"; # Pipes animation, optional theme number N
    };
  }
  // lib.optionalAttrs (moduleSystem != "darwin") {
    # Weekly tldr cache refresh; Persistent catches up a missed run at next login/boot
    systemd.user.services.tldr-update = {
      Unit.Description = "Update the tldr page cache";
      Service = {
        Type = "oneshot";
        ExecStart = "${lib.getExe' pkgs.tealdeer "tldr"} --update";
      };
    };
    systemd.user.timers.tldr-update = {
      Unit.Description = "Weekly tldr page cache refresh";
      Timer = {
        OnCalendar = "weekly";
        Persistent = true;
        RandomizedDelaySec = "1h";
      };
      Install.WantedBy = [ "timers.target" ];
    };
  }
  // lib.optionalAttrs (moduleSystem == "darwin") {
    launchd.agents.tldr-update = {
      enable = true;
      config = {
        ProgramArguments = [
          (lib.getExe' pkgs.tealdeer "tldr")
          "--update"
        ];
        StartInterval = 604800; # 7 days
        RunAtLoad = false;
      };
    };
  };

  darwin.ifEnabled = _: {
    environment.systemPackages = sharedPackages;
  };
}
