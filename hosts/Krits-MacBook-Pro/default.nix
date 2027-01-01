{ delib, ... }:
let
  myGitUserName = "Krit Pio Nicol";
  # Nerd Font by nixpkgs `nerd-fonts` attribute: "fira-code" or { main; family; propo; mono; }. null = fallback
  myFont = null;
in
delib.host {
  name = "Krits-MacBook-Pro";
  type = "desktop";

  homeManagerSystem = "aarch64-darwin";

  myconfig =
    { myconfig, ... }:
    {
      constants = {
        hostname = "Krits-MacBook-Pro";
        user = "krit";
        uid = 501;
        font = myFont;

        terminal.name = "kitty";
        shell = "fish";
        # No browser: this host is CI-only (the physical MacBook Pro no longer
        # exists) and firefox-unwrapped currently has no cached
        # aarch64-darwin binary, forcing a from-source build that times out
        # CI. "" opts out of the forced browser fallback in
        # home-packages-darwin.nix.
        browser = "";
        editor = "nvim";
        fileManager = "yazi";

        darwinStateVersion = 4;
        homeStateVersion = "25.11";

        gitUserName = myGitUserName;
        gitUserEmail = "githubgitlabmain.hu5b7@passfwd.com";

        theme = {
          polarity = "dark";
          base16Theme = "gruvbox-material-dark-soft";
          catppuccin = false;
          catppuccinFlavor = "macchiato";
          catppuccinAccent = "mauve";
        };
      };

      cachix = {
        enable = true;
        push = true;
        authTokenPath = "/run/secrets/cachix-push-token";
      };

      attic = {
        enable = true;
        push = true;
        serverUrl = "http://${myconfig.krit.services.nas.host}:8081";
        cacheName = "krit-nix";
        publicKey = "krit-nix:whY2oqegMU3c1dowH39O7Z7I3aAfwMpB/WZNy0/wykk=";
        authTokenPath = "/run/secrets/attic-push-token";
      };

      programs = {
        bat.enable = true;
        obs.enable = true; # recordings folder fix only (OBS itself is the homebrew cask)
        direnv.enable = true;
        eza.enable = true;
        fastfetch.enable = true;
        statix.enable = false;
        comma.enable = true;
        git.enable = true;
        lazygit.enable = true;
        starship.enable = true;
        tmux.enable = true;
        fzf.enable = true;
        fzf.nix-search-tv.enable = false;
        television.enable = false;
        zoxide.enable = true;
        nix-alias-browser.enable = true;
        headroom.enable = false;
        agent-reach = {
          enable = true;
          browserChannels = false;
        };
        # mcpSecrets / mcpEnv default in users/krit/common/programs/claude-code/claude-code-personal.nix
        claude-code.enable = true;
        vikunja-desktop.enable = false;

        thunderbird = {
          enable = false;
          sopsFile = ../../users/krit/common/sops/krit-common-secrets-sops.yaml;
          accounts = [
            {
              name = "gmail";
              addressLocalSecretName = "thunderbird_gmail_address_local";
              addressDomainSecretName = "thunderbird_gmail_address_domain";
              realName = myGitUserName;
              flavor = "gmail.com";
              primary = true;
              authentication = "login";
              passwordSecretName = "thunderbird_gmail_app_password";
            }
            {
              name = "outlook";
              addressLocalSecretName = "thunderbird_outlook_address_local";
              addressDomainSecretName = "thunderbird_outlook_address_domain";
              realName = myGitUserName;
              flavor = "outlook.office365.com";
            }
          ];
        };

        codex.enable = false;
        # Disabled: CI-only host, and herdr (herdr-nix) has no aarch64-darwin
        # cache, so a cold run builds herdr-core/-tui/-app from source; their
        # zig fetchDeps network fetches hung CI until the 150-minute timeout.
        herdr.enable = false;
        npm = {
          enable = true;
          hostPackages = [ ]; # host-specific npm packages go here; shared ones live in npm-common
        };
        prismlauncher.enable = false;
        pay-respects.enable = true;
        shell-aliases.enable = true;
        shell-env.javaHome = true;
        sidra.enable = false;
      };

      stylix = {
        enable = true;
      };

      nh = {
        enable = true;
        gcd = "30d";
        gcn = "10";
      };
      nix-sweeps.enable = false;

      home-packages.enable = true;

      darwin.services.external = {
        dotfiles.enable = true;
        dotfiles-private.enable = true;
      };

      # ---------------------------------------------------------------
      # 🍎 DARWIN-ONLY MODULES
      # ---------------------------------------------------------------
      krit = {
        commonSopsSecrets.enable = true;

        programs = {
          direnv.enable = false;
          discord.enable = true;
          neovim.enable = true;
          firefox.enable = false;
          librewolf.enable = false;
          yazi.enable = false;
          proton-cli.enable = false;
          ranger.enable = false;
          shell-aliases.enable = true;
          claude-code-personal.enable = true;
          claude-code-wrappers = {
            enable = true;
            # CI-only host: python313 packages have no aarch64-darwin cache, so torch, onnxruntime and gdal would compile
            pythonEnv = false;
          };
          alacritty.enable = false;

          kitty.enable = true;
        };

        services = {
          nas = {
            Krits-MacBook-Pro-borg-backup.enable = true;
            opencloud.enable = true;
            smb.enable = true;
            sshfs.enable = false;
          };

          Krits-MacBook-Pro = {
            local-packages.enable = true;
          };

          local-packages-common.enable = true;
          npm-common.enable = true;

          network-tools.enable = true;
        };

        home.base.enable = true;

        system = {
          git-ssh-signing.enable = true;
          ssh-config = {
            enable = true;
            gatewayAlias = true;
          };
        };
      };
    };
}
