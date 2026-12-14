{ delib
, pkgs
, lib
, config
, ...
}:
delib.module {
  name = "programs.cosmic";
  options = delib.singleEnableOption false;

  nixos.ifEnabled = {
    services = {
      desktopManager.cosmic = {
        enable = true;
        showExcludedPkgsWarning = false;
      };
      displayManager.cosmic-greeter.enable = false;
    };

    environment = {
      cosmic.excludePackages = with pkgs; [
        cosmic-app-library
        cosmic-edit
        cosmic-files
        cosmic-player
        cosmic-store
        cosmic-term
        cosmic-viewer # image viewer role comes from mime.nix
        cosmic-reader # PDF viewer role comes from mime.nix
        cosmic-monitor # system monitor comes from local-packages-common.nix
      ];

      systemPackages = lib.optionals config.stylix.enable (
        let
          tkFont = family: ''
            (
                family: "${family}",
                weight: Normal,
                stretch: Normal,
                style: Normal,
            )
          '';
        in
        [
          (pkgs.linkFarm "cosmic-tk-fonts" [
            {
              name = "share/cosmic/com.system76.CosmicTk/v1/interface_font";
              path = pkgs.writeText "interface_font" (tkFont config.stylix.fonts.sansSerif.name);
            }
            {
              name = "share/cosmic/com.system76.CosmicTk/v1/monospace_font";
              path = pkgs.writeText "monospace_font" (tkFont config.stylix.fonts.monospace.name);
            }
          ])
        ]
      );
    };
  };
}
