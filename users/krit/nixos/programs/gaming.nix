{ delib, pkgs, lib, config, ... }:
delib.module {
  name = "krit.programs.gaming";

  options = delib.moduleOptions {
    enable = delib.boolOption false;
    gpu = lib.mkOption {
      type = lib.types.nullOr (lib.types.enum [ "amd" "nvidia" "intel" ]);
      default = null;
      description = "GPU vendor of the host; required when gaming is enabled, selects the vendor-specific gaming extras.";
    };
    amdLact = delib.boolOption false;
    xone = delib.boolOption true;
  };

  nixos.ifEnabled = { cfg, ... }: {
    assertions = [
      {
        assertion = cfg.gpu != null;
        message = "krit.programs.gaming.gpu is not set: set it to \"amd\", \"nvidia\" or \"intel\" in the host file (hosts/<host>/default.nix).";
      }
      {
        assertion = !cfg.amdLact || cfg.gpu == "amd";
        message = "krit.programs.gaming.amdLact needs krit.programs.gaming.gpu = \"amd\".";
      }
      {
        assertion = cfg.gpu != "nvidia" || builtins.elem "nvidia" config.services.xserver.videoDrivers;
        message = "krit.programs.gaming.gpu = \"nvidia\" needs the host to configure the NVIDIA driver itself (services.xserver.videoDrivers = [ \"nvidia\" ] and hardware.nvidia in the host system.nix).";
      }
    ];

    myconfig.programs.prismlauncher.enable = lib.mkDefault true;

    programs = {
      steam = {
        enable = true;
        remotePlay.openFirewall = true;
        localNetworkGameTransfers.openFirewall = true;
        gamescopeSession.enable = true;
        extest.enable = true;
        extraCompatPackages = [ pkgs.proton-ge-bin ];
        protontricks.enable = true;
      };
      gamemode = {
        enable = true;
        settings = {
          general.renice = 10;
          gpu.apply_gpu_optimisations = "accept-responsibility";
        };
      };
      gamescope = {
        enable = true;
        capSysNice = true;
      };
    };

    hardware = {
      graphics = {
        enable = true;
        enable32Bit = true;
        extraPackages =
          lib.optional (cfg.gpu == "intel") pkgs.intel-media-driver
          ++ lib.optional (cfg.gpu == "nvidia") pkgs.nvidia-vaapi-driver;
      };
      xone.enable = cfg.xone;
      steam-hardware.enable = true;
      amdgpu.overdrive.enable = cfg.amdLact;
    };

    services = {
      udev.packages = [ pkgs.game-devices-udev-rules ];
      lact.enable = cfg.amdLact;
    };

    boot.kernel.sysctl."vm.max_map_count" = 2147483642;

    environment.systemPackages = with pkgs; [
      wineWow64Packages.stagingFull
      winetricks
      lutris
      heroic
      bottles
      mangohud
      goverlay
      vulkan-tools
    ];
  };
}
