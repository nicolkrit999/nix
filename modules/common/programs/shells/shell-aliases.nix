{ delib, moduleSystem, lib, pkgs, ... }:
delib.module {
  name = "programs.shell-aliases";
  options = delib.singleEnableOption true;

  home.ifEnabled =
    { myconfig, ... }:
    let
      pythonEnv = pkgs.python3.withPackages (ps: [ ps.requests ]);
      npu = pkgs.writeShellScriptBin "npu" ''
        export NIX_PREFETCH_URL="${pkgs.nix}/bin/nix-prefetch-url"
        exec ${pythonEnv}/bin/python3 -I ${./npu.py} "$@"
      '';

      tpmReenroll = pkgs.writeShellScriptBin "tpm-reenroll" ''
        set -euo pipefail
        pcrs="7" # PCR 7 = Secure Boot state; PCR 0+2 change on every firmware update
        mappers=$(${pkgs.util-linux}/bin/lsblk -rno NAME,TYPE \
          | ${pkgs.gawk}/bin/awk '$2=="crypt"{print $1}')
        if [ -z "$mappers" ]; then
          echo "No active LUKS/crypt devices found - nothing to do."
          exit 0
        fi
        sudo -v
        for name in $mappers; do
          dev=$(sudo ${pkgs.cryptsetup}/bin/cryptsetup status "$name" \
            | ${pkgs.gawk}/bin/awk '/device:/{print $2}')
          [ -z "$dev" ] && { echo "Could not resolve backing device for '$name', skipping."; continue; }
          echo "Re-enrolling TPM2 (PCRs $pcrs) for $name -> $dev"
          sudo ${pkgs.systemd}/bin/systemd-cryptenroll --wipe-slot=tpm2 "$dev" || true
          sudo ${pkgs.systemd}/bin/systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs="$pcrs" "$dev"
        done
        echo "Done. Reboot to confirm auto-unlock."
      '';

      flakeDir = "~/${myconfig.constants.flakeDir}";
      usersDir = ../../../../users;
      sopsOwners = lib.filter
        (d: builtins.pathExists (usersDir + "/${d}/common/sops/${d}-common-secrets-sops.yaml"))
        (lib.attrNames (lib.filterAttrs (_: t: t == "directory") (builtins.readDir usersDir)));
      sopsOwner =
        if lib.elem myconfig.constants.user sopsOwners || sopsOwners == [ ]
        then myconfig.constants.user
        else lib.head sopsOwners;
      isImpure = myconfig.constants.nixImpure;
      isNixOS = moduleSystem == "nixos";
      isDarwin = moduleSystem == "darwin";
      isHome = moduleSystem == "home";

      rebuild =
        verb: if isImpure then "sudo nixos-rebuild ${verb} --flake . --impure" else "nh os ${verb} ${flakeDir}";

      nixosSwitchCmd = rebuild "switch";
      nixosBootCmd = rebuild "boot";
      nixosTestCmd = rebuild "test";

      nixosUpdateCmd =
        if isImpure then
          "nix flake update && sudo nixos-rebuild switch --flake . --impure"
        else
          "nh os switch --update ${flakeDir}";

      nixosDryCmd =
        if isImpure then
          "nixos-rebuild dry-build --flake . --impure"
        else
          "nh os switch ${flakeDir} --dry";

      nixosOfflineCmd =
        if isImpure then
          "sudo nixos-rebuild switch --flake . --impure --offline"
        else
          "nh os switch ${flakeDir} -- --offline";

      atticEnabled = myconfig.attic.enable && myconfig.attic.push;
      cachixEnabled = myconfig.cachix.enable && myconfig.cachix.push;

      currentSystem = "/run/current-system";
      systemProfile = "/nix/var/nix/profiles/system";

      atticCache = myconfig.attic.cacheName;
      atticPush =
        path: "nix path-info -r ${path} | attic push --ignore-upstream-cache-filter -j 8 nas-push:${atticCache} --stdin";

      cName = myconfig.cachix.name;
      cachixTokenPath = myconfig.cachix.authTokenPath;
      cachixPush =
        path:
        if cachixTokenPath != "" then
          "nix path-info -r ${path} | CACHIX_AUTH_TOKEN=\"$(cat ${cachixTokenPath})\" cachix push ${cName}"
        else
          "nix path-info -r ${path} | cachix push ${cName}";

      shc = script: "sh -c ${lib.escapeShellArg script}";

      pushAliases =
        lib.optionalAttrs atticEnabled
          {
            attic-push = shc (atticPush currentSystem); # Push the current system closure to Attic
          }
        // lib.optionalAttrs cachixEnabled {
          cachix-push = shc (cachixPush currentSystem); # Push the current system closure to Cachix
        };

      wrapCaches =
        path: cmd:
        let
          pushLines =
            (lib.optional atticEnabled "${atticPush path} || true")
            ++ (lib.optional cachixEnabled "${cachixPush path} || true");
        in
        if pushLines == [ ] then cmd
        else "${cmd} && ${shc (lib.concatStringsSep "; " pushLines)}";

      wrapCurrent = wrapCaches currentSystem;

      nixosSwitchWrapped = wrapCurrent nixosSwitchCmd;
      nixosUpdateWrapped = wrapCurrent nixosUpdateCmd;
      nixosBootWrapped = wrapCaches systemProfile nixosBootCmd;

      darwinRebuildCmd = "sudo darwin-rebuild switch --flake .#${myconfig.constants.hostname} --impure";

      darwinSwitchCmd =
        if isImpure then darwinRebuildCmd else "nh darwin switch ${flakeDir}";
      darwinUpdateCmd =
        if isImpure then
          "nix flake update && ${darwinRebuildCmd}"
        else
          "nix flake update && nh darwin switch ${flakeDir}";
      darwinDryCmd =
        if isImpure then
          "darwin-rebuild build --flake .#${myconfig.constants.hostname} --impure --dry-run"
        else
          "nh darwin switch ${flakeDir} --dry";
      darwinOfflineCmd =
        if isImpure then "${darwinRebuildCmd} --offline" else "nh darwin switch ${flakeDir} -- --offline";

      darwinSwitchWrapped = wrapCurrent darwinSwitchCmd;
      darwinUpdateWrapped = wrapCurrent darwinUpdateCmd;
      darwinSwitchFallbackWrapped = wrapCurrent "${darwinSwitchCmd} --fallback";

      nixosSwitchFallbackWrapped = wrapCurrent "${nixosSwitchCmd} --fallback";
      nixosSwitchNoSubstWrapped = wrapCurrent "${nixosSwitchCmd} --option substitute false";
      nixosSwpureCmd =
        if myconfig.nh.enable then "nh os switch ${flakeDir}" else "sudo nixos-rebuild switch --flake .";

      hmTarget = ".#${myconfig.constants.user}@${myconfig.constants.hostname}";
      hmImpure = lib.optionalString isImpure " --impure";

      hasImpermanence = myconfig.services.impermanence.enable or false;
      rootConfigName = if hasImpermanence then "persist" else "root";
      shell = myconfig.constants.shell;
    in
    lib.mkMerge [
      {
        home.packages = [ npu ] ++ lib.optionals isNixOS [ tpmReenroll ];

        home.shellAliases = {
          # --- Nix maintenance ---
          dedup = "nix store optimise"; # Deduplicate the Nix store
          cg = "nix-collect-garbage -d"; # Delete old generations and garbage-collect
          nix-gc-roots = "nix-store --gc --print-roots"; # List Nix GC roots
          deadnixfixall = "nix run github:astro/deadnix -- -e ${flakeDir}"; # Remove unused Nix code in the flake
          deadnixscanall = "nix run github:astro/deadnix -- ${flakeDir}"; # Scan the flake for unused Nix code

          # --- Flake & formatting ---
          fmt-dry = "cd ${flakeDir} && git add -A && nix fmt -- --check"; # Check Nix formatting without changing files
          fmt = "cd ${flakeDir} && git add -A && nix fmt"; # Format the flake with nix fmt
          cdnix = "cd ${flakeDir}"; # Go to the flake directory

          # --- Search & navigation ---
          fzf-prev = "fzf --preview=\"cat {}\""; # fzf with a file preview
          fzf-editor = "fzf -m --print0 --preview='cat {}' | xargs -0 -r -o $EDITOR"; # Multi-select files with fzf and open in $EDITOR
          zlist = "zoxide query -l -s"; # List zoxide entries with scores

          # --- Secrets ---
          sops-main = "cd ${flakeDir} && $EDITOR .sops.yaml"; # Edit .sops.yaml
          sops-common = "cd ${flakeDir}/users/${sopsOwner}/common/sops && sops ${sopsOwner}-common-secrets-sops.yaml"; # Edit the common secrets
          sops-host = "cd ${flakeDir} && sops hosts/${myconfig.constants.hostname}/${myconfig.constants.hostname}-secrets-sops.yaml"; # Edit this hosts secrets
        };
      }

      (lib.mkIf (shell == "bash") {
        home.shellAliases = {
          # --- Shell reload ---
          bashrc = "source ~/.bashrc"; # Reload the shell rc file
        };
      })

      (lib.mkIf (shell == "zsh") {
        home.shellAliases = {
          # --- Shell reload ---
          zshrc = "source ~/.zshrc"; # Reload the shell rc file
        };
      })

      (lib.mkIf (shell == "fish") {
        home.shellAliases = {
          # --- Shell reload ---
          fishrc = "source ~/.config/fish/config.fish"; # Reload the shell rc file
        };
      })

      (lib.mkIf myconfig.nix-sweeps.enable {
        home.shellAliases = {
          # --- Nix sweeps ---
          cleanup = "nix-sweep -p default system"; # nix-sweep with the default policy
          cleanup-ask = "nix-sweep -p ask system"; # nix-sweep, asking before removal
        };
      })

      (lib.mkIf myconfig.programs.tmux.enable {
        home.shellAliases = {
          # --- Tmux ---
          tksession = "tmux kill-session -t"; # Kill a tmux session by name
          tks = "tmux kill-server"; # Kill the tmux server
        };
      })

      (lib.mkIf (myconfig.services.snapshots.enable or false) {
        home.shellAliases = {
          # --- Snapshots ---
          snap-list-home = "snapper -c home list"; # List snapper home snapshots
          snap-list-root = "sudo snapper -c ${rootConfigName} list"; # List snapper root snapshots
        };
      })

      (lib.mkIf (isNixOS || isDarwin) {
        home.shellAliases = pushAliases;
      })

      (lib.mkIf isNixOS {
        home.shellAliases = {
          # --- System rebuild ---
          su = "su -l"; # Login shell as another user
          swboot = "cd ${flakeDir} && git add -A && ${nixosBootWrapped}"; # Rebuild for next boot
          swtest = "cd ${flakeDir} && git add -A && ${nixosTestCmd}"; # Rebuild and activate without a boot entry
          swdry = "cd ${flakeDir} && git add -A && ${nixosDryCmd}"; # Dry-run rebuild
          sw = "cd ${flakeDir} && ${nixosSwitchWrapped}"; # Rebuild and switch
          swfall = "cd ${flakeDir} && ${nixosSwitchFallbackWrapped}"; # Rebuild and switch with --fallback
          gsw = "cd ${flakeDir} && git add -A && ${nixosSwitchWrapped}"; # Stage all, rebuild and switch
          gswfall = "cd ${flakeDir} && git add -A && ${nixosSwitchFallbackWrapped}"; # Stage all, rebuild and switch with --fallback
          gswoff = "cd ${flakeDir} && git add -A && ${nixosOfflineCmd}"; # Stage all, rebuild offline
          swsrc = "cd ${flakeDir} && git add -A && ${nixosSwitchNoSubstWrapped}"; # Stage all, rebuild without substitutes
          swoff = "cd ${flakeDir} && ${nixosOfflineCmd}"; # Rebuild offline
          tswsrc = "cd ${flakeDir} && git add -A && time ${nixosSwitchNoSubstWrapped}"; # Timed rebuild without substitutes

          nfc = "cd ${flakeDir} && git add -A && nix flake check"; # Stage all, nix flake check
          nfcall = "cd ${flakeDir} && git add -A && nix flake check --all-systems"; # Flake check for all systems
          upd = "cd ${flakeDir} && git add -A && ${nixosUpdateWrapped}"; # Update flake inputs and switch

          swpure = "cd ${flakeDir} && git add -A && ${nixosSwpureCmd}"; # Pure rebuild and switch
          swimpure = "cd ${flakeDir} && git add -A && sudo nixos-rebuild switch --flake . --impure"; # Impure rebuild and switch

          pkgs-home = "$EDITOR ${flakeDir}/modules/nixos/toplevel/home-packages-nixos.nix"; # Edit the home packages list
          pkgs-host = "$EDITOR ${flakeDir}/hosts/${myconfig.constants.hostname}/local-packages.nix"; # Edit this hosts local packages

          se = "sudoedit"; # sudoedit
          reb-uefi = "systemctl reboot --firmware-setup"; # Reboot into UEFI setup
        };
      })

      (lib.mkIf isHome {
        home.shellAliases = {
          # --- Home-manager rebuild ---
          sw = "cd ${flakeDir} && home-manager switch -b hm-backup --flake ${hmTarget}${hmImpure}"; # Rebuild and switch
          gsw = "cd ${flakeDir} && git add -A && home-manager switch -b hm-backup --flake ${hmTarget}${hmImpure}"; # Stage all, rebuild and switch
          swdry = "cd ${flakeDir} && git add -A && home-manager build --flake ${hmTarget}${hmImpure}"; # Dry-run rebuild
          upd = "cd ${flakeDir} && git add -A && nix flake update && home-manager switch -b hm-backup --flake ${hmTarget}${hmImpure}"; # Update flake inputs and switch
          hm-gens = "home-manager generations"; # List home-manager generations
          nfc = "cd ${flakeDir} && git add -A && nix flake check${hmImpure}"; # Stage all, nix flake check
        };
      })

      (lib.mkIf isDarwin {
        home.shellAliases = {
          # --- System rebuild ---
          sw = "cd ${flakeDir} && ${darwinSwitchWrapped}"; # Rebuild and switch
          swfall = "cd ${flakeDir} && ${darwinSwitchFallbackWrapped}"; # Rebuild and switch with --fallback
          gsw = "cd ${flakeDir} && git add -A && ${darwinSwitchWrapped}"; # Stage all, rebuild and switch
          gswfall = "cd ${flakeDir} && git add -A && ${darwinSwitchFallbackWrapped}"; # Stage all, rebuild and switch with --fallback
          swdry = "cd ${flakeDir} && git add -A && ${darwinDryCmd}"; # Dry-run rebuild
          gswoff = "cd ${flakeDir} && git add -A && ${darwinOfflineCmd}"; # Stage all, rebuild offline

          nfc = "cd ${flakeDir} && git add -A && nix flake check --impure"; # Stage all, nix flake check
          upd = "cd ${flakeDir} && git add -A && ${darwinUpdateWrapped}"; # Update flake inputs and switch

          # --- Homebrew ---
          brew-upd = "brew update && brew upgrade"; # Update Homebrew and upgrade packages
          brew-upd-res = "brew update-reset"; # Reset-update Homebrew
          brew-inst = "brew install"; # Install a brew formula
          brew-inst-cask = "brew install --cask"; # Install a brew cask
          brew-search = "brew search"; # Search Homebrew
          brew-clean = "brew cleanup"; # Clean up Homebrew

          # --- macOS ---
          caff = "caffeinate"; # Prevent sleep (caffeinate)
          xcodeaccept = "sudo xcodebuild -license accept"; # Accept the Xcode license
          changehosts = "sudo -e /etc/hosts"; # Edit /etc/hosts
          cleardns = "sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder"; # Flush the DNS cache

          pkgs-home = "$EDITOR ${flakeDir}/modules/darwin/toplevel/home-packages-darwin.nix"; # Edit the home packages list
          pkgs-host = "$EDITOR ${flakeDir}/hosts/${myconfig.constants.hostname}/local-packages.nix"; # Edit this hosts local packages
        };
      })
    ];
}
