{ delib
, inputs
, lib
, ...
}:
delib.module {
  name = "krit.home.base";
  options = delib.singleEnableOption false;

  home.always = { cfg, ... }: {
    imports = [
      ({ config, ... }: {
        # GTK replaces the symlink on sidebar edits; a second .hm-backup would abort activation
        xdg.configFile."gtk-3.0/bookmarks" = lib.mkIf (cfg.enable && config.gtk.enable && config.gtk.gtk3.enable) { force = true; };
      })
    ];
  };

  home.ifEnabled = { myconfig, ... }:
    let
      homeDir = "/home/${myconfig.constants.user}";
    in
    {
      home.stateVersion = "25.11";
      home.username = myconfig.constants.user;
      home.homeDirectory = homeDir;

      gtk.gtk3.bookmarks = [
        "file://${homeDir}/Documents"
        "file://${homeDir}/Pictures"
        "file://${homeDir}/Videos"
        "file://${homeDir}/Downloads"
        "file://${homeDir}/${myconfig.constants.flakeDir} nix"
        "file://${homeDir}/momentary momentary"
        "file:///mnt mnt"
      ];

      home.activation.createHostDirs = inputs.home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        run mkdir -p \
          "$HOME/Pictures/wallpapers" \
          "$HOME/momentary" \
          "$HOME/Music/shortwave" \
          "$HOME/Music/miscellaneous" \
          "$HOME/.config/portainer-mcp" \
          "$HOME/github-repos/personal" \
          "$HOME/github-repos/others/clone" \
          "$HOME/github-repos/others/forks" \
          "$HOME/github-repos/momentary" || true
      '';
    };
}
