{ delib
, pkgs
, ...
}:
delib.module {
  name = "krit.services.Krits-MacBook-Pro.local-packages";
  options = delib.singleEnableOption false;
  darwin.ifEnabled =
    { myconfig, ... }:
    {
      environment.systemPackages = with pkgs; [
        # CLI tools
        carbon-now-cli
        cbonsai
        fd
        ffmpeg
        gh
        grex
        htop
        inetutils
        lsof
        mediainfo
        nix-search-cli
        ntfs3g
        ripgrep
        stow
        tree
        unzip
        upterm
        wakeonlan
        yt-dlp
        zip
        zlib

        # Development
        mars-mips
        xcodegen

        # Apps
        notion-app
      ];

      homebrew = {
        enable = true;
        onActivation = {
          autoUpdate = false;
          upgrade = false;
          cleanup = "none";
        };

        brews = [
          "direnv"
          "node"
          "pipes-sh"
        ];

        casks = [
          # Apps
          "claude"
          "dash"
          "github"
          "iterm2"
          "microsoft-teams"
          "obs"
          "openlogi"
          "only-switch"
          "pearcleaner"
          "pycharm"
          "signal"
          "tailscale-app"
          "telegram"
          "utm"
          "vlc"

          # System
        ] ++ myconfig.constants.resolvedFont.casks ++ [
          "macfuse"
        ];
      };
    };
}
