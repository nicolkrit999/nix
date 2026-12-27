{ delib
, lib
, pkgs
, moduleSystem
, ...
}:
delib.module {
  name = "krit.programs.shell-aliases";
  options = delib.singleEnableOption false;

  myconfig.ifEnabled.programs.nix-alias-browser.descriptionSources = [ ./krit-shell-aliases.nix ];

  home.ifEnabled =
    { myconfig, ... }:
    let
      isDarwin = moduleSystem == "darwin";
      devBase = "~/github-repos/personal/developing-projects";

      gitCommit = pkgs.writeShellApplication {
        name = "gac";
        runtimeInputs = [ pkgs.git pkgs.coreutils ];
        bashOptions = [ ];
        text = ''
          if ! git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
            echo "Error: $(pwd) is not a git repository."
            exit 1
          fi
          echo "Processing repository: $(pwd)"
          git add .
          git commit -m "General-$(date +%Y-%m-%d)"
          git push
        '';
      };

      gitCommitMsg = pkgs.writeShellApplication {
        name = "gacm";
        runtimeInputs = [ pkgs.git pkgs.coreutils ];
        bashOptions = [ ];
        text = ''
          if ! git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
            echo "Error: $(pwd) is not a git repository."
            exit 1
          fi
          read -rp "Enter commit message: " msg
          if [ -z "$msg" ]; then
            echo "Aborting: Commit message cannot be empty."
            exit 1
          fi
          echo "Processing repository: $(pwd)"
          git add .
          git commit -m "$msg"
          git push
        '';
      };
    in
    lib.mkMerge [
      {
        home.packages = lib.optionals myconfig.programs.git.enable [ gitCommit gitCommitMsg ];

        programs.bash.shellAliases.sudo = "sudo ";
        programs.zsh.shellAliases.sudo = "sudo ";

        home.shellAliases = {
          # --- Shell basics ---
          c = "clear"; # Clear the terminal
          h = "history"; # Show shell history
          grep = "grep --color=auto"; # Grep with colored matches
          untar = "tar -xvzf"; # Extract a .tar.gz archive
          del = "sudo rm -r"; # Recursively delete with sudo
          cp = "cp -i"; # Copy, ask before overwriting
          mkdir = "mkdir -p"; # Create directories, parents included

          # --- Navigation ---
          ".1" = "cd .."; # Up 1 directory
          ".2" = "cd ../.."; # Up 2 directories
          ".3" = "cd ../../.."; # Up 3 directories
          ".4" = "cd ../../../.."; # Up 4 directories
          ".5" = "cd ../../../../.."; # Up 5 directories
          ".6" = "cd ../../../../../.."; # Up 6 directories

          down = "cd ~/Downloads"; # Go to ~/Downloads
          config = "cd ~/.config"; # Go to ~/.config
          share = "cd ~/.local/share/"; # Go to ~/.local/share
          opt = "cd /opt/"; # Go to /opt
          tmp = "cd /tmp/"; # Go to /tmp
          bin = "cd /bin/"; # Go to /bin
          etc = "cd /etc/"; # Go to /etc
          usr = "cd /usr/"; # Go to /usr
          pictures = "cd ~/Pictures/"; # Go to ~/Pictures
          doc = "cd ~/Documents/"; # Go to ~/Documents
          dot = "cd ~/dotfiles"; # Go to ~/dotfiles

          dev-projects = "cd ${devBase}/"; # Go to the developing-projects root
          dev-java = "cd ${devBase}/java-projects/"; # Go to the Java projects
          dev-python = "cd ${devBase}/python-projects/"; # Go to the Python projects
          dev-latex = "cd ${devBase}/latex-projects/"; # Go to the LaTeX projects
          dev-web = "cd ${devBase}/web-development/"; # Go to the web projects

          # --- Misc ---
          sshtailscale = "ssh krit@nicol-nas"; # SSH to the NAS over Tailscale
          nixdev = "nix develop"; # Enter the flake dev shell
        };
      }

      (lib.mkIf isDarwin {
        home.shellAliases = {
          # --- Platform (macOS) ---
          reb = "sudo reboot"; # Reboot
          shut = "sudo shutdown -h now"; # Shut down now
          home = "cd /Users"; # Go to the users home root
          videos = "cd ~/Movies/"; # Go to the videos folder
        };
      })

      (lib.mkIf (!isDarwin) {
        home.shellAliases = {
          # --- Platform (Linux) ---
          reb = "reboot"; # Reboot
          shut = "shutdown -h now"; # Shut down now
          home = "cd /home/"; # Go to the users home root
          videos = "cd ~/Videos/"; # Go to the videos folder
          lib = "cd /lib/"; # Go to /lib
          temp = "cd ~/Templates/"; # Go to ~/Templates
        };
      })

      (lib.mkIf myconfig.programs.bat.enable {
        home.shellAliases = {
          # --- Viewing (bat) ---
          cat = "bat --color=auto"; # no colors when captured: "always" broke lazygit's `lg` cd-on-exit
          pcat = "bat --style=plain"; # bat plain, no decorations
        };
      })

      (lib.mkIf myconfig.programs.eza.enable {
        home.shellAliases = {
          # --- Listing (eza) ---
          l = "eza -lh --icons=auto"; # Long list with icons
          ls = "eza -1  --icons=auto"; # One-per-line list with icons
          ll = "eza -lha --icons=auto --sort=name --group-directories-first"; # Long list incl. hidden, dirs first
          ld = "eza -lhD --icons=auto"; # List directories only
          lt = "eza --icons=auto --tree"; # Tree view
        };
      })

      (lib.mkIf myconfig.programs.zoxide.enable {
        home.shellAliases = {
          # --- Zoxide ---
          zoxide-add-recursive = "zoxide add **/"; # Add all subdirectories to zoxide
        };
      })

      (lib.mkIf myconfig.programs.git.enable {
        home.shellAliases = {
          # --- Git ---
          clone = "git clone"; # Clone a repository
          gc = "git checkout"; # Checkout a branch or commit
          gm = "git commit -m"; # Commit with an inline message
          gmer = "git merge"; # Merge a branch
          gs = "git status"; # Show working tree status
          gp = "git pull"; # Pull from remote
          gP = "git push"; # Push to remote
          clonedepth1 = "git clone --depth=1 "; # Shallow clone (depth 1)
          gitkeep = "find . -type d -empty -not -path './.git/*' -exec touch {}/.gitkeep \\;"; # Add .gitkeep to every empty directory
          gaall = "git add -A"; # Stage all changes
          gac = "${gitCommit}/bin/gac"; # Add all, commit 'General-<date>' and push
          gacm = "${gitCommitMsg}/bin/gacm"; # Add all, commit with a prompted message and push
        };
      })
    ];
}
