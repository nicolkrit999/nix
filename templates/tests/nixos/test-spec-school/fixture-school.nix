flake: host:
let
  lib = flake.inputs.nixpkgs.lib;
  fx = import ../../lib/fixture-personal.nix flake;
  on = path: lib.setAttrByPath ([ "myconfig" ] ++ path ++ [ "enable" ]) true;
in
fx.mk {
  hostname = host;
  type = if host == "nixos-laptop" then "laptop" else "desktop";
  modules = [
    fx.disk
    ({ config, ... }:
      let
        monitors = map (output: { inherit output; mode = "1920x1080@60"; position = "auto"; scale = 1.5; }) [ "DP-1" "DP-2" ];
      in
      {
        myconfig = {
          constants = {
            gitUserName = "Fixture Base";
            gitUserEmail = config.myconfig.krit.system.git-ssh-signing.allowedSignersEmail;
            browser = "firefox";
            terminal.name = "kitty";
            editor = "vim";
            fileManager = "ranger";
            shell = "fish";
            homeStateVersion = lib.mkForce "25.11";
            keyboardLayout = "us";
            theme.catppuccin = true;
          };
          stylix.enable = true;
          bluetooth.enable = true;
          programs = {
            hyprland = {
              inherit monitors;
              execOnce = [ "fixture-base-app" ];
              monitorWorkspaces = map (n: { workspace = toString n; monitor = "DP-1"; }) (lib.range 1 10);
            };
            kde.pinnedApps = [ "github-desktop.desktop" "org.kde.dolphin.desktop" ];
          };
          krit = {
            specializations.school.enable = true;
            services = {
              windows-mount.uuid = "0000000000000000";
              data-disk.uuid = "00000000-0000-0000-0000-000000000000";
              printing = {
                enable = host != "nixos-laptop";
                printers = [{ name = "fixture"; address = "192.0.2.1"; }];
                defaultPrinter = "fixture";
                fallbackPrinter = "fixture";
                fallbackProbeHost = "192.0.2.1";
              };
            };
          };
        };
        sops.age.sshKeyPaths = [ "/persist/etc/ssh/ssh_host_ed25519_key" ];
      })
  ] ++ map on [
    [ "programs" "hyprland" ]
    [ "programs" "git" ]
    [ "programs" "kde" ]
    [ "programs" "niri" ]
    [ "programs" "kitty" ]
    [ "programs" "yazi" ]
    [ "programs" "obs" ]
    [ "services" "impermanence" ]
    [ "services" "tailscale" ]
    [ "services" "localsend" ]
    [ "services" "sddm-astronaut" ]
    [ "services" "external" "dotfiles-private" ]
    [ "services" "snapshots" ]
    [ "krit" "services" "cloud" "googleDrive" ]
    [ "krit" "services" "cloud" "onedrivePersonal" ]
    [ "krit" "services" "cloud" "pcloud" ]
    [ "krit" "services" "cloud" "protonDrive" ]
    [ "krit" "services" "nas" "desktop-borg-backup" ]
    [ "krit" "services" "nas" "opencloud-mount" ]
    [ "krit" "services" "nas" "smb" ]
    [ "krit" "services" "nas" "sshfs" ]
    [ "krit" "services" "windows-mount" ]
    [ "krit" "services" "data-disk" ]
    [ "krit" "services" "flatpak-common" ]
    [ "krit" "services" "desktop" "local-packages" ]
    [ "krit" "services" "laptop" "local-packages" ]
    [ "krit" "services" "local-packages-common" ]
    [ "krit" "services" "network-tools" ]
    [ "krit" "system" "ssh-config" ]
    [ "krit" "system" "git-ssh-signing" ]
    [ "krit" "home" "base" ]
    [ "krit" "programs" "dolphin" ]
    [ "krit" "programs" "gaming" ]
    [ "krit" "programs" "proton-cli" ]
    [ "krit" "programs" "pwas" ]
    [ "krit" "programs" "zen-browser" ]
    [ "krit" "programs" "yazi" ]
    [ "krit" "programs" "neovim" ]
    [ "krit" "programs" "direnv" ]
    [ "programs" "direnv" ]
    [ "specializations" "guest" ]
    [ "specializations" "secure-travel" ]
    [ "krit" "programs" "claude-code-wrappers" ]
    [ "krit" "programs" "claude-code-personal" ]
    [ "krit" "programs" "discord" ]
    [ "programs" "discord" ]
    [ "programs" "claude-code" ]
    [ "programs" "claude-desktop" ]
    [ "programs" "agent-reach" ]
    [ "programs" "vikunja-desktop" ]
    [ "programs" "spotifyAdblock" ]
    [ "programs" "sidra" ]
    [ "programs" "concord" ]
    [ "programs" "npm" ]
    [ "programs" "openlogi" ]
    [ "programs" "prismlauncher" ]
    [ "programs" "thunderbird" ]
    [ "programs" "zapfast" ]
  ];
}
