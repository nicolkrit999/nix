{ delib
, lib
, config
, ...
}:
delib.module {
  name = "krit.services.nas.laptop-borg-backup";
  myconfig.ifEnabled.programs.nix-alias-browser.descriptionSources = [ ./borg-backup-laptop.nix ];
  options = with delib; moduleOptions {
    enable = boolOption false;
    passphraseFile = strOption "";
    sshKeyPath = strOption "";
  };

  nixos.ifEnabled =
    { cfg, myconfig, ... }:
    let
      nas = myconfig.krit.services.nas;
      nasUser = "krit";
      nasPath = "/volume1/Default-volume-1/0001_Docker/borgitory/${config.networking.hostName}";
    in
    {
      assertions = [
        {
          assertion = cfg.passphraseFile != "";
          message = "krit.services.nas.laptop-borg-backup.passphraseFile is empty: the borg passphrase secret path is required.";
        }
        {
          assertion = cfg.sshKeyPath != "";
          message = "krit.services.nas.laptop-borg-backup.sshKeyPath is empty: the borg SSH key secret path is required.";
        }
      ];

      sops.secrets.borg-passphrase = { };
      sops.secrets.borg-private-key = { };
      myconfig.krit.services.nas.laptop-borg-backup = {
        passphraseFile = lib.mkDefault config.sops.secrets.borg-passphrase.path;
        sshKeyPath = lib.mkDefault config.sops.secrets.borg-private-key.path;
      };

      # Borg's cache and security dir (repo-location record) must outlive the tmpfs root,
      # otherwise every boot rebuilds the cache and re-trusts the repo.
      environment.persistence."/persist".directories = lib.mkIf myconfig.services.impermanence.enable [ "/var/lib/borgmatic" ];

      services.borgmatic = {
        enable = true;
        configurations."laptop-data" = {
          source_directories = [
            config.users.users.${myconfig.constants.user}.home
            "/persist"
          ];
          repositories = [
            {
              path = "ssh://${nasUser}@${nas.host}${nasPath}";
              label = "nas-repo";
            }
          ];
          exclude_patterns = [
            # Generic Electron cache junk (Discord, Obsidian, VSCode, Slack, Element, ...)
            "*/blob_storage" # Electron apps
            "*/Code Cache" # VSCode & Electron apps
            "*/DawnWebGPUCache" # Electron apps
            "*/GPUCache" # Electron apps
            "*/PersistentCache" # Common in Spotify/Media apps
            "*/Session Storage" # Electron apps

            # Noisy file extensions
            "*.bak" # Backup files
            "*.iso" # Disk Images
            "*.log" # Log files
            "*.qcow2" # QEMU Disks
            "*.sock" # Socket files
            "*.tmp" # Temporary files
            "*.vdi" # VirtualBox Disks

            # Heavy standard directories
            "/home/*/.cache" # The standard Linux cache folder
            "/home/*/.gvfs" # gvfsd-fuse mount: root gets EACCES (no allow_other) -> borg exit 105
            "/home/*/.config/Actual/Cache" # Actual Budget Electron cache
            "/home/*/.config/Actual/Crashpad"
            "/home/*/.config/discord/Cache" # Discord cache
            "/home/*/.config/discord/DawnGraphiteCache"
            "/home/*/.config/discord/discord_asset_cache"
            "/home/*/.config/discord/Service Worker"
            "/home/*/.config/whatsapp-electron" # WhatsApp cache
            "/home/*/.local/share/baloo" # KDE File Indexer (huge)
            "/home/*/.local/share/recent-documents"
            # Steam: games, downloads and client runtime are re-downloadable; compatdata
            # (Proton prefixes with non-cloud saves), userdata, config and sourcemods stay
            "/home/*/.local/share/Steam/steamapps/common"
            "/home/*/.local/share/Steam/steamapps/downloading"
            "/home/*/.local/share/Steam/steamapps/temp"
            "/home/*/.local/share/Steam/steamapps/shadercache"
            "/home/*/.local/share/Steam/steamapps/workshop"
            "/home/*/.local/share/Steam/appcache"
            "/home/*/.local/share/Steam/config/htmlcache"
            "/home/*/.local/share/Steam/logs"
            "/home/*/.local/share/Steam/package"
            "/home/*/.local/share/Steam/steamrt64"
            "/home/*/.local/share/Steam/ubuntu12_32"
            "/home/*/.local/share/Steam/ubuntu12_64"
            "/home/*/.local/share/Steam/linux32"
            "/home/*/.local/share/Steam/linux64"
            "/home/*/.local/share/Steam/bin"
            "/home/*/.local/share/Steam/clientui"
            "/home/*/.local/share/Steam/steamui"
            "/home/*/.local/share/Steam/graphics"
            "/home/*/.local/share/Steam/public"
            "/home/*/.local/share/Steam/resource"
            "/home/*/.local/share/Steam/tenfoot"
            "/home/*/.local/share/Steam/legacycompat"
            "/home/*/.local/share/Trash"
            "/home/*/.local/state" # Often contains logs/history
            "/home/*/.wine/" # Wine Prefixes (re-create as needed)
            "/home/*/Downloads"
            "/home/*/Videos/obs" # OBS recordings (large, re-recordable); other videos stay backed up
            "/home/*/winboat/" # Wine Prefixes (re-create as needed)

            # Browsers (heavy, synced via their cloud accounts)
            "/home/*/.antigravity"
            "/home/*/.config/Antigravity"
            "/home/*/.config/chromium"
            "/home/*/.config/google-chrome"
            "/home/*/.config/google-chrome-headless"
            "/home/*/.config/net.imput.helium"
            "/home/*/.config/zen" # declarative, relogin is fine
            "/home/*/.librewolf" # anchored: borg patterns are root-relative
            "/home/*/.librewolf-policyroot"
            "/home/*/.mozilla"

            # Developer tools and languages
            "*/.direnv" # any depth
            "*/.venv" # any depth
            "*/node_modules" # any depth (borg fnmatch: * crosses /)
            "/home/*/.cargo"
            "/home/*/.compose-cache"
            "/home/*/.config/Code"
            "/home/*/.config/Code-School"
            "/home/*/.config/Cursor"
            "/home/*/.distrobox-bin"
            "/home/*/.dotnet"
            "/home/*/.eclipse"
            "/home/*/.gradle"
            "/home/*/.headroom"
            "/home/*/.impeccable"
            "/home/*/.java"
            "/home/*/.local/share/actual-mcp/node_modules"
            "/home/*/.local/share/media-downloader/bin"
            "/home/*/.local/share/nix-doom"
            "/home/*/.local/share/school-env"
            "/home/*/.local/share/uv"
            "/home/*/.m2" # Java Maven
            "/home/*/.npm"
            "/home/*/.npm-global"
            "/home/*/.p2" # Eclipse
            "/home/*/.sqldeveloper"
            "/home/*/.var/app/*/cache" # Flatpak caches
            "/home/*/.vscode" # Extensions are re-downloadable
            "/home/*/distrobox-bin"

            # Specific app clutter
            "/home/*/.config/libreoffice/*/cache"
            "/home/*/.config/sops/*"
            "/home/*/.config/yazi/*"
            "/home/*/.local/share/.quickshell-lockscreen.*" # Ryoku lockscreen temp files
            "/home/*/.local/share/containers" # Podman/Containers cache
            "/home/*/.local/share/nvim"
            "/home/*/.local/share/qylock/themes" # Ryoku, re-downloadable
            "/home/*/.local/share/ryogami/lens/models" # Ryoku, re-downloadable models
            "/home/*/.local/share/skwd-lens/models" # Ryoku, re-downloadable models
            "/home/*/.local/share/TelegramDesktop/tdata/emoji"
            "/home/*/.local/share/TelegramDesktop/tdata/temp"
            "/home/*/.local/share/voxtype/models" # Ryoku, re-downloadable models
            "/home/*/.local/share/Zeal" # Offline doc sets (re-downloadable)

            # Claude desktop
            "/home/*/.config/Claude/Cache"
            "/home/*/.config/Claude/claude-code"
            "/home/*/.config/Claude/claude-code-vm"
            "/home/*/.config/Claude/Code Cache"
            "/home/*/.config/Claude/Crashpad"
            "/home/*/.config/Claude/logs"
            "/home/*/.config/Claude/vm_bundles"

            # Claude Code (projects, memory, settings, history stay)
            "/home/*/.claude/debug"
            "/home/*/.claude/image-cache"
            "/home/*/.claude/paste-cache"
            "/home/*/.claude/plugins/cache"
            "/home/*/.claude/plugins/marketplaces"
            "/home/*/.claude/security/agent-sdk-venv"
            "/home/*/.claude/shell-snapshots"
            "/home/*/.claude/statsig"
            "/home/*/.claude/telemetry"
            "/home/*/.claude/todos"
            "/home/*/.local/share/claude/versions" # Claude Code binaries

            # Game launcher data (instances, accounts and cfg stay)
            "/home/*/.local/share/PrismLauncher/assets"
            "/home/*/.local/share/PrismLauncher/cache"
            "/home/*/.local/share/PrismLauncher/libraries"
            "/home/*/.local/share/PrismLauncher/meta"

            # Other game launchers: re-downloadable runners, runtimes and installs are
            # skipped; Wine prefixes (non-cloud saves), mods and configs stay
            "/home/*/.local/share/lutris/runners"
            "/home/*/.local/share/lutris/runtime"
            "/home/*/.local/share/lutris/covers"
            "/home/*/.local/share/lutris/banners"
            "/home/*/.local/share/lutris/coverart"
            "/home/*/.local/share/bottles/runners"
            "/home/*/.local/share/bottles/runtimes"
            "/home/*/.local/share/bottles/dxvk"
            "/home/*/.local/share/bottles/vkd3d"
            "/home/*/.local/share/bottles/nvapi"
            "/home/*/.local/share/bottles/latencyflex"
            "/home/*/.local/share/bottles/temp"
            "/home/*/.local/share/bottles/templates"
            "/home/*/.local/share/bottles/winebridge"
            "/home/*/.config/heroic/tools"
            "/home/*/.config/heroic/store_cache"
            "/home/*/.config/heroic/Cache"
            "/home/*/.config/heroic/GPUCache"
            "/home/*/.config/heroic/Code Cache"
            # borg matches re: against the path without its leading slash
            "re:^home/[^/]+/Games/Heroic/(?!Prefixes$)[^/]+$" # Heroic installs; Prefixes stay
            "/home/*/.local/share/PrismLauncher/metacache"

            # Indexes and package stores
            "/home/*/.local/share/akonadi"
            "/home/*/.local/share/flatpak" # Flatpak runtimes/apps (re-installable)
            "/home/*/.local/share/gvfs-metadata"
            "/home/*/.local/share/kactivitymanagerd"
            "/home/*/.var/app/com.rtosta.zapzap" # removed ZapZap leftover

            # Clipboard history and Telegram client
            "/home/*/.config/tgt"
            "/home/*/.local/share/tgt" # only holds the login session
            "/home/*/.local/share/vicinae/clipboard-data"
            "/home/*/.local/share/vicinae/clipboard.db*" # incl. -wal/-shm; shortcuts/snippets are kept

            # Electron app web storage and caches
            "/home/*/.config/discord/Crashpad"
            "/home/*/.config/discord/IndexedDB"
            "/home/*/.config/discord/Local Storage"
            "/home/*/.config/discord/logs"
            "/home/*/.config/Equicord/Equicord/Cache"
            "/home/*/.config/Equicord/Equicord/Code Cache"
            "/home/*/.config/Equicord/Equicord/GPUCache"
            "/home/*/.config/Sidra/Cache"
            "/home/*/.config/Sidra/IndexedDB"
            "/home/*/.config/Sidra/Local Storage"
            "/home/*/.config/Vikunja Desktop/Cache"
            "/home/*/.config/Vikunja Desktop/IndexedDB"
            "/home/*/.config/Vikunja Desktop/Local Storage"

            # Folders backed up elsewhere or deliberately kept out of the repo
            "/home/*/.ssh" # Private keys stay out of the backup
            "/home/*/dotfiles" # Dotfiles repository
            "/home/*/dotfiles-private" # Private dotfiles repository
            "/home/*/github-repos" # Git repositories (includes the wallpapers repo)

            # Other
            "/home/*/.cloudflared" # was misspelled .clouflared, never matched
            "/home/*/.steam"
            "/home/*/.themes"
            "/home/*/momentary"

            # /persist: snapshots and re-creatable system state stay out of the backup
            "/persist/.snapshots"
            "/persist/var/cache/fscache"
            "/persist/var/lib/containers"
            "/persist/var/lib/docker"
            "/persist/var/lib/flatpak"
            "/persist/var/tmp"

            # lanzaboote signing keys: a root-only secret that never goes into the repo; the
            # encrypted offline copy is the backup (Documentation/usage/secure-boot/lanzaboote.md)
            myconfig.services.lanzaboote.pkiBundle
          ];

          encryption_passcommand = "cat ${cfg.passphraseFile}";
          compression = "auto,zstd";
          ssh_command = "ssh -i ${cfg.sshKeyPath} -o IdentitiesOnly=yes";
          # Changing the repository URL makes borg treat the repo as relocated: a fresh
          # security dir records the new location, an existing one aborts the run.
          borg_base_directory = "/var/lib/borgmatic";
          keep_daily = 14;
          keep_weekly = 8;
          keep_monthly = 24;
          keep_yearly = 3;
          checks = [
            { name = "repository"; frequency = "2 weeks"; }
            { name = "archives"; frequency = "2 weeks"; }
          ];
          check_last = 3;
        };
      };
      # The packaged borgmatic.timer ships OnCalendar=daily; list entries add to it
      # and the empty string resets it, so only the time below remains.
      systemd.timers.borgmatic.timerConfig = {
        OnCalendar = [ "" "10:00" ];
        Persistent = true;
        RandomizedDelaySec = "10m";
      };
      # The packaged service has ConditionACPower=true, which silently skipped the
      # 10:00 run on battery; the empty string resets the condition.
      systemd.services.borgmatic.unitConfig.ConditionACPower = "";
      myconfig.services.tailscale.enable = true;
    };

  home.ifEnabled.home.shellAliases = {
    # --- Borg ---
    borg-status = "journalctl -fu borgmatic"; # Follow the borgmatic journal
    borg-manual = "sudo borgmatic --verbosity 1 --stats --progress"; # Run a manual backup with stats
    borg-unlock = "sudo borgmatic break-lock"; # Break a stale borg lock
  };
}
