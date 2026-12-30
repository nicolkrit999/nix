{ delib
, config
, lib
, pkgs
, ...
}:
delib.module {
  name = "services.sensor-panel";

  # The panel is never a normal monitor: its EDID marks it non-desktop and this draws on it through
  # a DRM lease. Runs under Hyprland, niri and mango only (not KDE, driftwm, guest or safe mode).
  options =
    with delib;
    moduleOptions {
      enable = boolOption false;
      connector = strOption ""; # e.g. "DP-3"
      # Blank the panel when none of these is powered; empty = every other connected connector
      mainConnectors = listOfOption str [ ];
      # hwmon selectors are "<chip name>/<temperature label>"; empty = shown as "--"
      cpuTempSensor = strOption "";
      cpuTempLimit = intOption 95;
      cpuLiquidSensor = strOption "";
      gpuPciAddress = strOption ""; # amdgpu card, e.g. "0000:03:00.0"
      gpuLiquidSensor = strOption "";
    };

  nixos.ifEnabled =
    { cfg, myconfig, ... }:
    let
      hasStylixPalette =
        (myconfig.stylix.enable or false)
        && (builtins.tryEval config.lib.stylix.colors.base00).success;
      scheme =
        if hasStylixPalette then
          pkgs.writeText "sensor-panel-scheme.yaml"
            (lib.concatMapStrings
              (n: "base0${n}: \"${config.lib.stylix.colors.withHashtag."base0${n}"}\"\n")
              (lib.stringToCharacters "0123456789ABCDEF"))
        else
          "${pkgs.base16-schemes}/share/themes/${myconfig.constants.theme.base16Theme}.yaml";
      python = pkgs.python3.withPackages (p: [ p.pillow p.pywayland ]);
      args = lib.cli.toCommandLineShellGNU { } {
        inherit (cfg) connector;
        inherit scheme;
        libdrm = "${lib.getLib pkgs.libdrm}/lib/libdrm.so.2";
        font = "${pkgs.nerd-fonts.jetbrains-mono}/share/fonts/truetype/NerdFonts/JetBrainsMono/JetBrainsMonoNerdFont-Regular.ttf";
        main-connector = cfg.mainConnectors;
        cpu-temp-sensor = cfg.cpuTempSensor;
        cpu-temp-limit = cfg.cpuTempLimit;
        cpu-liquid-sensor = cfg.cpuLiquidSensor;
        gpu-pci-address = cfg.gpuPciAddress;
        gpu-liquid-sensor = cfg.gpuLiquidSensor;
      };
      scripts = pkgs.linkFarm "sensor-panel-scripts" {
        "sensor-panel.py" = ./sensor-panel.py;
        "metrics.py" = ./metrics.py;
      };
      sensorPanel = pkgs.writeShellScriptBin "sensor-panel" ''
        exec ${python}/bin/python3 -I -B ${scripts}/sensor-panel.py ${args} "$@"
      '';
    in
    {
      assertions = [
        {
          assertion = cfg.connector != "";
          message = "myconfig.services.sensor-panel.connector must be set when the panel is enabled.";
        }
      ];

      environment.systemPackages = [ sensorPanel ];

      # TEMPORARY: a refused DRM lease segfaults Hyprland. Drop once aquamarine's CDRMLease::create
      # no longer revokes a lease the kernel never granted.
      nixpkgs.overlays = [
        (_: prev: {
          hyprland = prev.hyprland.override {
            aquamarine = prev.aquamarine.overrideAttrs (old: {
              patches = (old.patches or [ ]) ++ [ ./aquamarine-refused-lease.patch ];
            });
          };
        })
      ];

      systemd.user.services.sensor-panel = {
        description = "In-case sensor panel";
        wantedBy = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        startLimitIntervalSec = 0;
        unitConfig = {
          ConditionUser = "!@system";
          ConditionEnvironment = [
            "|XDG_CURRENT_DESKTOP=Hyprland"
            "|XDG_CURRENT_DESKTOP=niri"
            "|XDG_CURRENT_DESKTOP=mango"
          ];
        };
        serviceConfig = {
          ExecStart = lib.getExe sensorPanel;
          Restart = "on-failure";
          RestartSec = 5;
          Nice = 10;
        };
      };
    };
}
