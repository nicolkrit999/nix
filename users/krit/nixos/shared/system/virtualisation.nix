{ delib, pkgs, lib, inputs, ... }:
delib.module {
  name = "krit.system.virtualisation";
  myconfig.ifEnabled.programs.nix-alias-browser.descriptionSources = [ ./virtualisation.nix ];
  options = delib.singleEnableOption false;

  nixos.ifEnabled = {
    virtualisation = {
      docker.enable = true;
      docker.daemon.settings."mtu" = 1450;
      podman = {
        enable = true;
        dockerCompat = false;
      };
    };

    environment.systemPackages = with pkgs; [
      distrobox # Allow to use other os package manager
      distroshelf # Gui manager for distrobox
      boxbuddy # Unofficial GUI for managing your Distroboxes
      openssl # Used to generate post-quantum certificates (ML-DSA/ML-KEM)
    ] ++ lib.optionals pkgs.stdenv.hostPlatform.isx86_64 [ winboat ];
  };

  # Nothing exports here automatically; the dir is for manual `distrobox-export --export-path`
  home.ifEnabled = _: {
    home.shellAliases = {
      # --- Virtualisation ---
      dbx = "DBX_CONTAINER_MANAGER=podman distrobox"; # distrobox using podman
    } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isx86_64 {
      win-start = "docker start WinBoat && echo 'Winboat-windows-vm started'"; # Start the WinBoat Windows VM
      win-stop = "docker stop WinBoat && echo 'Winboat-windows-vm stopped'"; # Stop the WinBoat Windows VM
    };

    home.sessionPath = [ "$HOME/.distrobox-bin" ];

    home.activation.createDistroboxBin = inputs.home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run mkdir -p "$HOME/.distrobox-bin" || true
    '';
  };
}
