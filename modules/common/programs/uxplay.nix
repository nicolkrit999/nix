{ delib, pkgs, lib, ... }:
delib.module {
  name = "programs.uxplay";

  options = delib.moduleOptions {
    enable = delib.boolOption false;
    serverName = delib.strOption "UxPlay";
    appendHostname = delib.boolOption true;
    basePort = lib.mkOption {
      type = lib.types.port;
      default = 7100;
      description = "Base port passed as -p; UxPlay uses TCP and UDP base..base+2.";
    };
    pinEnable = delib.boolOption true;
    pinFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Runtime path of a file holding a fixed PIN (kept out of the store); null means a random on-screen PIN.";
    };
    registerClients = delib.boolOption true;
    videoSink = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "GStreamer video sink passed as -vs; null lets GStreamer choose.";
    };
    audioSink = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "GStreamer audio sink passed as -as; null lets GStreamer choose.";
    };
    deviceId = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}");
      default = null;
      description = "Fixed MAC-format Device ID passed as -m, so iOS pairing survives interface changes; null uses the hardware MAC.";
    };
    fullscreen = delib.boolOption false;
    extraArgs = delib.listOfOption lib.types.str [ ];
  };

  home.ifEnabled = { cfg, ... }:
    let
      staticArgs =
        [ "-n" cfg.serverName ]
        ++ lib.optional (!cfg.appendHostname) "-nh"
        ++ [ "-p" (toString cfg.basePort) ]
        ++ lib.optional cfg.registerClients "-reg"
        ++ lib.optionals (cfg.videoSink != null) [ "-vs" cfg.videoSink ]
        ++ lib.optionals (cfg.audioSink != null) [ "-as" cfg.audioSink ]
        ++ lib.optionals (cfg.deviceId != null) [ "-m" cfg.deviceId ]
        ++ lib.optional cfg.fullscreen "-fs"
        ++ cfg.extraArgs;

      pinFromFile = cfg.pinEnable && cfg.pinFile != null;

      # Not "uxplay": collides with pkgs.uxplay in home.packages.
      uxplay-mirror = pkgs.writeShellApplication {
        name = "uxplay-mirror";
        runtimeInputs = [ pkgs.uxplay pkgs.coreutils ];
        text = ''
          pin_args=(${lib.optionalString (cfg.pinEnable && !pinFromFile) "-pin"})
          ${lib.optionalString pinFromFile ''
            pin_args=(-pin "$(tr -d '[:space:]' < ${lib.escapeShellArg cfg.pinFile})")
          ''}
          exec uxplay ${lib.escapeShellArgs staticArgs} "''${pin_args[@]}" "$@"
        '';
      };
    in
    {
      home.packages = [ pkgs.uxplay uxplay-mirror ];

      # Launcher entry (vicinae etc.); Linux only, macOS has no XDG desktop entries.
      xdg.desktopEntries = lib.mkIf pkgs.stdenv.isLinux {
        uxplay-mirror = {
          name = "UxPlay Mirror";
          comment = "AirPlay screen mirroring receiver for iPhone/iPad";
          exec = "uxplay-mirror";
          icon = "video-display";
          terminal = false;
          categories = [ "AudioVideo" "Video" "Network" ];
        };
      };
    };

  nixos.ifEnabled = { cfg, ... }:
    let
      ports = lib.range cfg.basePort (cfg.basePort + 2);
    in
    {
      services.avahi = {
        enable = true;
        openFirewall = true;
        settings.publish.disable-publishing = false;
      };

      networking.firewall = {
        allowedTCPPorts = ports;
        allowedUDPPorts = ports;
      };
    };
}
