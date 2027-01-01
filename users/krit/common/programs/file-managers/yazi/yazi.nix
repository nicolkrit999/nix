{ delib
, pkgs
, lib
, moduleSystem
, config
, ...
}:
delib.module {
  name = "krit.programs.yazi";
  options = delib.singleEnableOption false;

  myconfig.ifEnabled.stylix.targets.yazi.enable = false;

  myconfig.ifEnabled.programs.yazi = {
    enable = true;
    extraPackages = with pkgs; [
      # Archives
      gnutar
      ouch
      p7zip
      unzip
      zip

      # Preview tools
      chafa
      eza # piper directory-tree previewer
      exiftool
      ffmpeg
      glow # faster-piper "*.md" previewer
      hexyl # faster-piper fallback previewer
      jq
      mediainfo
      poppler-utils # pdftoppm/pdftotext for the PDF previewer (bare `poppler` ships only libs, and collides with poppler-utils in buildEnv)
      rich-cli
      sqlite # sqlite3, used by the faster-piper SQLite schema previewer
      ueberzugpp

      # Search and navigation
      fd
      fzf
      ripgrep
      zoxide

      # Misc
      trash-cli
      vt-cli
    ]
    ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [ xdg-utils ];
  };

  home.ifEnabled =
    { myconfig
    , ...
    }:
    let
      isNixOS = moduleSystem == "nixos";
      isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
      isLinux = pkgs.stdenv.hostPlatform.isLinux;
      nasRoot = myconfig.krit.services.nas.mountRoot;
      nasCondition =
        if isDarwin then
          ''cwd:find("^${nasRoot}")''
        else
          ''cwd:find("^${nasRoot}") or cwd:find("^/home/${myconfig.constants.user}/Documents/nicol%-nas")'';
      # gio/gtk-launch are Linux-only: the helper and its opener entry are never evaluated on darwin.
      yaziOpenWith = pkgs.writeShellApplication {
        name = "yazi-open-with";
        runtimeInputs = with pkgs; [
          coreutils
          fzf
          gawk
          glib # gio
          gnused
          gtk3 # gtk-launch
        ];
        text = ''
          if [ $# -lt 1 ] || [ -z "$1" ]; then
            echo "usage: yazi-open-with <file>" >&2
            exit 2
          fi

          if ! file=$(realpath -- "$1" 2>/dev/null); then
            echo "yazi-open-with: no such file: $1" >&2
            exit 1
          fi

          mime=$(gio info --attributes=standard::content-type -- "$file" 2>/dev/null \
            | awk '/standard::content-type:/ { print $2; exit }') || true
          if [ -z "$mime" ]; then
            echo "yazi-open-with: could not determine the MIME type of $file" >&2
            exit 1
          fi

          listing=$(LC_ALL=C gio mime "$mime" 2>/dev/null || true)
          default=$(printf '%s\n' "$listing" | sed -n 's/^Default application for .*: //p' | head -n 1)

          apps=()
          if [ -n "$default" ]; then
            apps+=("$default")
          fi
          while IFS= read -r id; do
            [ -n "$id" ] || continue
            case " ''${apps[*]:-} " in
              *" $id "*) continue ;;
            esac
            apps+=("$id")
          done < <(printf '%s\n' "$listing" | awk '
            /^(Registered|Recommended) applications:/ { on = 1; next }
            /^[^\t]/ { on = 0 }
            on && /^\t/ { sub(/^\t+/, ""); print }
          ')

          if [ "''${#apps[@]}" -eq 0 ]; then
            echo "yazi-open-with: no applications are associated with $mime" >&2
            exit 1
          fi

          lines=""
          for id in "''${apps[@]}"; do
            if [ "$id" = "$default" ]; then
              lines+="* $id"$'\n'
            else
              lines+="  $id"$'\n'
            fi
          done

          choice=$(printf '%s' "$lines" | fzf --no-multi --reverse --height=40% \
            --prompt="Menu ($mime)> " --header="* = default application") || exit 0

          id=''${choice#??}
          [ -n "$id" ] || exit 0

          exec gtk-launch "$id" "$file"
        '';
      };
      # Linux-only like yazi-open-with. Exit status: 0 ejected, 2 refused (nothing touched), 3 unmounted but
      # not powered off, anything else failed. The mount is found lexically in the kernel table, so no
      # network filesystem is ever stat'ed, let alone unmounted.
      yaziSafeEject = pkgs.writeShellApplication {
        name = "yazi-safe-eject";
        runtimeInputs = with pkgs; [
          coreutils
          jq
          udisks # udisksctl; udisksd itself comes from services.udisks2
          util-linux # findmnt, lsblk
        ];
        text = ''
          refuse() {
            echo "''${1:-Not a removable drive}"
            exit 2
          }

          if [ $# -ne 2 ] || { [ "$1" != check ] && [ "$1" != eject ]; }; then
            echo "usage: yazi-safe-eject check|eject <path>" >&2
            exit 64
          fi
          mode=$1
          path=$2
          [[ $path == /run/media/* ]] || refuse

          mount=$(findmnt --kernel --list --json --nofsroot --output TARGET,SOURCE,FSTYPE \
            | jq -c --arg p "$path" '
                [ .filesystems[]
                  | .target as $t
                  | select($p == $t or ($p | startswith(($t | rtrimstr("/")) + "/"))) ]
                | sort_by(.target | length)
                | last // empty')
          [ -n "$mount" ] || refuse
          target=$(jq -r .target <<<"$mount")
          source=$(jq -r .source <<<"$mount")
          fstype=$(jq -r .fstype <<<"$mount")
          [[ $target == /run/media/* ]] || refuse
          [[ $source == /dev/* && -b $source ]] || refuse
          # fuseblk (ntfs-3g) is backed by a block device; every other fuse type is not a drive
          case $fstype in
            fuse | fuse.*) refuse ;;
          esac

          # Physical disk(s) under the source, walking through partitions and LUKS
          disks=$(lsblk --json --paths --inverse --output NAME,TYPE,TRAN,RM "$source" \
            | jq -c '[ .. | objects | select(has("name") and ((.children // []) | length == 0)) ] | unique_by(.name)')
          [ "$(jq length <<<"$disks")" = 1 ] || refuse
          disk=$(jq -r '.[0].name' <<<"$disks")
          type=$(jq -r '.[0].type' <<<"$disks")
          tran=$(jq -r '.[0].tran' <<<"$disks")
          removable=$(jq -r '.[0].rm' <<<"$disks")
          [[ $type == disk || $type == rom ]] || refuse
          if [ "$tran" != usb ]; then
            # lsblk flags soldered eMMC as hotplug too, so SD cards are told apart through sysfs
            name=''${disk##*/}
            [[ $name == mmcblk* ]] || refuse
            [[ $removable == true || $(cat "/sys/class/block/$name/device/type" 2>/dev/null) == SD ]] || refuse
          fi

          tree=$(lsblk --json --paths --output NAME,TYPE,MOUNTPOINTS "$disk")
          # deepest mountpoint first, so nested mounts of the same disk come off in order
          mounts=$(jq -c '
            [ .. | objects | select(has("name")) | .name as $dev
              | .mountpoints[]? | select(. != null) | { dev: $dev, mp: . } ]
            | unique | sort_by(.mp | length) | reverse' <<<"$tree")
          outside=$(jq -r 'map(select(.mp | startswith("/run/media/") | not)) | first | .mp // empty' <<<"$mounts")
          [ -z "$outside" ] || refuse "Not ejected: the same disk is also mounted at $outside"

          if [ "$mode" = check ]; then
            jq -r '.[].mp' <<<"$mounts"
            exit 0
          fi

          done_list=""
          while IFS=$'\t' read -r -u 3 dev mp; do
            if ! out=$(udisksctl unmount --no-user-interaction --block-device "$dev" 2>&1); then
              echo "Could not unmount $mp, it stays mounted: $out"
              [ -z "$done_list" ] || echo "Already unmounted: $done_list"
              exit 1
            fi
            done_list+="''${done_list:+, }$mp"
          done 3< <(jq -r '.[] | [.dev, .mp] | @tsv' <<<"$mounts")

          while IFS= read -r -u 3 dev; do
            if ! out=$(udisksctl lock --no-user-interaction --block-device "$dev" 2>&1); then
              echo "Unmounted, but could not lock $dev: $out"
              exit 3
            fi
          done 3< <(jq -r '[ .. | objects | select(any(.children[]?; .type == "crypt")) | .name ] | unique | .[]' <<<"$tree")

          if ! out=$(udisksctl power-off --no-user-interaction --block-device "$disk" 2>&1); then
            echo "Unmounted, but power-off failed: $out"
            exit 3
          fi
          echo "Safe to remove $done_list"
        '';
      };
      # Linux-only: Yazi's yank buffer plus the system clipboard as a file list.
      yaziCopy = pkgs.writeShellApplication {
        name = "yazi-copy";
        runtimeInputs = with pkgs; [ coreutils jq wl-clipboard ];
        text = ''
          files=()
          for f in "$@"; do
            if [ -e "$f" ] || [ -L "$f" ]; then
              files+=("$f")
            fi
          done
          if [ "''${#files[@]}" -gt 0 ]; then
            realpath -smz -- "''${files[@]}" \
              | jq -Rrs 'split("\u0000")[] | select(. != "") | "file://" + (split("/") | map(@uri) | join("/")) + "\r"' \
              | wl-copy --type text/uri-list >/dev/null 2>&1 || true
          fi
          exec ya emit yank
        '';
      };
      # Share entries exist only where the providing module is enabled on this host.
      hasLocalsend = isLinux && lib.attrByPath [ "services" "localsend" "enable" ] false myconfig;
      hasTailscale = isLinux && lib.attrByPath [ "services" "tailscale" "enable" ] false myconfig;
      # tailscale itself comes from the system module (PATH), not from this closure.
      yaziTaildrop = pkgs.writeShellApplication {
        name = "yazi-taildrop";
        runtimeInputs = with pkgs; [ coreutils fzf gawk ];
        text = ''
          if [ $# -lt 1 ]; then
            echo "usage: yazi-taildrop <file>..." >&2
            exit 2
          fi
          if ! command -v tailscale >/dev/null 2>&1; then
            echo "yazi-taildrop: tailscale is not installed" >&2
            read -r -p "Press Enter to close" _ || true
            exit 1
          fi
          if ! targets=$(tailscale file cp --targets 2>&1) || [ -z "$targets" ]; then
            echo "yazi-taildrop: no Taildrop targets (is Tailscale up?)" >&2
            printf '%s\n' "$targets" >&2
            read -r -p "Press Enter to close" _ || true
            exit 1
          fi
          choice=$(printf '%s\n' "$targets" | fzf --no-multi --reverse --height=40% \
            --prompt="Taildrop> ") || exit 0
          host=$(printf '%s' "$choice" | awk -F'\t' '{ print $2 }')
          [ -n "$host" ] || exit 0
          tailscale file cp -- "$@" "$host:"
        '';
      };
      # Terminal-only VirusTotal check. API key: $VT_APIKEY, $VT_APIKEY_FILE or ~/.vt.toml (`vt init`).
      # Without a key it opens the web report for the file hash (a never-seen file shows VirusTotal's upload page).
      yaziVirustotal = pkgs.writeShellApplication {
        name = "yazi-virustotal";
        runtimeInputs = with pkgs; [ coreutils jq vt-cli ] ++ lib.optional isLinux xdg-utils;
        text = ''
          # Start and end with a cleared terminal (incl. scrollback) so back-to-back scans stay readable.
          wipe() { printf '\033[H\033[2J\033[3J'; }
          wipe
          trap wipe EXIT
          pause() { read -r -p "Press Enter to close" _ || true; }

          if [ $# -lt 1 ] || [ ! -f "$1" ]; then
            echo "yazi-virustotal: not a regular file: ''${1:-}" >&2
            pause
            exit 1
          fi
          file=$1
          hash=$(sha256sum -- "$file" | cut -d' ' -f1)
          echo "File:   $file"
          echo "SHA256: $hash"

          key=''${VT_APIKEY:-}
          if [ -z "$key" ] && [ -n "''${VT_APIKEY_FILE:-}" ] && [ -r "$VT_APIKEY_FILE" ]; then
            key=$(tr -d '[:space:]' < "$VT_APIKEY_FILE")
          fi
          args=()
          if [ -n "$key" ]; then
            args+=(--apikey "$key")
          elif [ ! -r "$HOME/.vt.toml" ]; then
            echo "No VirusTotal API key (VT_APIKEY / VT_APIKEY_FILE / ~/.vt.toml): opening the website."
            ${if isDarwin then "open" else "xdg-open"} "https://www.virustotal.com/gui/file/$hash" >/dev/null 2>&1 || true
            exit 0
          fi

          report() {
            vt file "$hash" "''${args[@]}" --format json 2>/dev/null | jq -r '
              .[0] as $f
              | ($f.last_analysis_stats // {}) as $s
              | "Verdict: \($s.malicious // 0) malicious, \($s.suspicious // 0) suspicious, \($s.harmless // 0) harmless, \($s.undetected // 0) undetected",
                ($f.popular_threat_classification.suggested_threat_label // empty | "Label:   \(.)"),
                ($f.last_analysis_results // {} | to_entries
                  | map(select(.value.category == "malicious" or .value.category == "suspicious"))
                  | .[] | "  \(.key): \(.value.result // .value.category)"),
                "Report:  https://www.virustotal.com/gui/file/\($f.sha256 // "")"'
          }

          if ! out=$(report) || [ -z "$out" ]; then
            echo "VirusTotal does not know this file yet."
            read -r -p "Upload it for analysis (it becomes visible to VirusTotal customers)? [y/N] " ans || ans=n
            case "$ans" in
              y | Y) ;;
              *) pause; exit 0 ;;
            esac
            echo "Uploading and waiting for the analysis (up to 5 minutes)..."
            log=$(mktemp)
            if timeout 300 vt scan file "$file" "''${args[@]}" --wait --format json >"$log" 2>&1; then
              echo "Analysis finished."
            else
              echo "vt scan did not finish cleanly (timeout, bad key or quota). Its output:"
              cat "$log"
            fi
            rm -f "$log"
            out=$(report) || out=""
            if [ -z "$out" ]; then
              out="No result yet. Check later: https://www.virustotal.com/gui/file/$hash"
            fi
          fi
          printf '%s\n' "$out"
          pause
        '';
      };
      # Declared by krit.commonSopsSecrets only when the key exists in the yaml.
      vtKeyFile = lib.attrByPath [ "sops" "secrets" "virustotal_api_key" "path" ] null config;
      virustotalRun =
        if vtKeyFile == null then
          "${lib.getExe yaziVirustotal} %s1"
        else
          "env VT_APIKEY_FILE=${lib.escapeShellArg vtKeyFile} ${lib.getExe yaziVirustotal} %s1";
      # Menu order after the first opener: open-with, copy, paste, print, localsend, taildrop, virustotal,
      # then the rest of the rule's own openers (Show EXIF, Reveal).
      openWithUse = lib.optionals isLinux [ "open-with" "copy" "paste" "print" ]
        ++ lib.optional hasLocalsend "localsend"
        ++ lib.optional hasTailscale "taildrop"
        ++ [ "virustotal" ];
      # these go after the first opener: Enter/o stays first
      withOpenWith = use: if use == [ ] then use else [ (lib.head use) ] ++ openWithUse ++ lib.tail use;
    in
    {
      assertions = [
        {
          assertion = lib.versionAtLeast pkgs.yazi.version "26.8.15";
          message = "krit.programs.yazi: faster-piper.yazi needs Yazi >= 26.8.15 (th.icon:match / Url.spec.is_search APIs), found ${pkgs.yazi.version}.";
        }
      ];

      programs.yazi = {
        shellWrapperName = "y";

        plugins = {
          # nurl https://github.com/alberti42/faster-piper.yazi v1.1.2
          faster-piper = pkgs.fetchFromGitHub {
            owner = "alberti42";
            repo = "faster-piper.yazi";
            tag = "v1.1.2";
            hash = "sha256-oTISgTkX2RjAN5CYiK/YRaXKd5+/9fGobxtMsOR1Vqg=";
          };

          # nixpkgs packages (follow flake.lock, not pinned here).
          # mkDefault: yazi-plugins.nix (nix-yazi-plugins) also defines some when enabled
          ouch = lib.mkDefault pkgs.yaziPlugins.ouch;
          piper = lib.mkDefault pkgs.yaziPlugins.piper;
          recycle-bin = lib.mkDefault pkgs.yaziPlugins.recycle-bin;
          # Upstream replaces Current.redraw without the drop zones; forced over nix-yazi-plugins.
          relative-motions = lib.mkForce (pkgs.yaziPlugins.relative-motions.overrideAttrs (old: {
            postPatch = (old.postPatch or "") + ''
              substituteInPlace main.lua --replace-fail \
                'ui.Text(linemodes):area(self._area):align(ui.Align.RIGHT),' \
                'ui.Text(linemodes):area(self._area):align(ui.Align.RIGHT), table.unpack(Dnd:new(self._area):redraw()),'
            '';
          }));
          rich-preview = lib.mkDefault pkgs.yaziPlugins.rich-preview;
          smart-enter = lib.mkDefault pkgs.yaziPlugins.smart-enter;
          smart-filter = lib.mkDefault pkgs.yaziPlugins.smart-filter;

          # nurl https://github.com/AnirudhG07/plugins-yazi 3f4f1a3ea58707ce87b6455ebc25e7954b261e43
          copy-file-contents =
            let
              src = pkgs.fetchFromGitHub {
                owner = "AnirudhG07";
                repo = "plugins-yazi";
                rev = "3f4f1a3ea58707ce87b6455ebc25e7954b261e43";
                hash = "sha256-hNw+1BRVHPR1LgUE6MYtnJEAO4fhSI3m+3M8wzw53UQ=";
              };
            in
            pkgs.runCommand "copy-file-contents.yazi" { } "cp -r ${src}/copy-file-contents.yazi $out";

          # Esc in visual mode only ends the range, so several ranges can be selected.
          smart-escape = pkgs.writeTextDir "main.lua" ''
            --- @sync entry
            local function entry()
              if cx.active.mode.is_visual then
                ya.emit("escape", { visual = true })
              else
                ya.emit("unyank", {})
                ya.emit("toggle_all", { state = "off" })
                ya.emit("escape", {})
              end
            end

            return { entry = entry }
          '';

          smart-remove = pkgs.writeTextDir "main.lua" ''
            local M = {}

            local get_cwd = ya.sync(function()
              return tostring(cx.active.current.cwd)
            end)

            function M:entry()
              local cwd = get_cwd()
              if ${nasCondition} then
                ya.emit("remove", { permanently = true })
              else
                ya.emit("remove", {})
              end
            end

            return M
          '';
        }
        // lib.optionalAttrs isLinux {
          safe-eject = pkgs.writeTextDir "main.lua" ''
            local M = {}

            local function local_path(url)
              if url.spec.is_regular or url.spec.is_search then
                return tostring(url.path)
              end
            end

            local function within(path, mounts)
              for _, m in ipairs(mounts) do
                if path == m or path:sub(1, #m + 1) == m .. "/" then
                  return m
                end
              end
            end

            local target = ya.sync(function()
              local hovered = cx.active.current.hovered
              return local_path(hovered and hovered.url or cx.active.current.cwd)
            end)

            local leave = ya.sync(function(_, mounts)
              local moved = false
              for i = 1, #cx.tabs do
                local tab = cx.tabs[i]
                local path = local_path(tab.current.cwd)
                local mount = path and within(path, mounts)
                if mount then
                  local dest = mount:match("^(.+)/[^/]*$")
                  if not dest or within(dest, mounts) then
                    dest = os.getenv("HOME")
                  end
                  ya.emit("cd", { Url(dest), tab = tab.id, raw = true })
                  moved = true
                end
              end
              return moved
            end)

            local function notify(level, content)
              ya.notify { title = "Eject", content = content, level = level, timeout = 8 }
            end

            local function helper(mode, path)
              local output, err = Command("${lib.getExe yaziSafeEject}")
                :arg({ mode, path })
                :cwd("/") -- the child must not keep the drive busy
                :stdout(Command.PIPED)
                :stderr(Command.PIPED)
                :output()
              if not output then
                notify("error", "Eject helper did not run: " .. tostring(err))
                return
              end
              local text = (output.stdout .. output.stderr):gsub("%s+$", "")
              return output.status.code, text
            end

            function M:entry()
              local path = target()
              if not path then
                return notify("warn", "Not a removable drive")
              end

              local code, text = helper("check", path)
              if not code then
                return
              elseif code == 2 then
                return notify("warn", text)
              elseif code ~= 0 then
                return notify("error", "Eject failed: " .. text)
              end

              local mounts = {}
              for line in text:gmatch("[^\n]+") do
                mounts[#mounts + 1] = line
              end
              if leave(mounts) then
                ya.sleep(0.5) -- yazi moves its process cwd asynchronously
              end

              code, text = helper("eject", path)
              if code then
                local levels = { [0] = "info", [2] = "warn", [3] = "warn" }
                notify(levels[code] or "error", text)
              end
            end

            return M
          '';
        };

        settings = {
          mgr = {
            ratio = [
              1
              4
              3
            ];
            sort_by = "alphabetical";
            sort_sensitive = false; # Disable case sensitivity. Keep disabled otherwise the sorting will be weird.
            sort_reverse = false; # true = Z to A, false = A to Z
            sort_dir_first = true; # Directories first
            sort_translit = false; # Disable transliteration (e.g., "ä" to "a")
            linemode = "custom_metadata"; # Custom linemode defined in init-lua.nix
            show_hidden = false; # Show hidden files. They can be viewed by pressing "."
            show_symlink = true; # Show symlink targets if a file is a symlink
            scrolloff = 22; # The number of files to keep above and below the cursor when moving through the file list.
            mouse_events = [
              "click" # Allows single click to select files
              "scroll" # Allows scrolling through the file list
              "drag" # Allows dragging to select multiple files. Some terminals may not support this.
            ];
          };

          preview = {
            wrap = "no"; # Whether long text lines wrap onto multiple lines
            tab_size = 2;
            max_width = 1920; # Maximum width for preview images
            max_height = 1080; # Maximum height for preview images
            cache_dir = "$HOME/.cache/yazi";
            image_delay = 20;
            image_filter = "lanczos3"; # Image scaling filter
            image_quality = 90;
            ueberzug_scale = 0.66;
            ueberzug_offset = [
              0
              0
              0
              0
            ];
          };

          opener = {
            edit = [
              {
                run = "\${EDITOR:-vi} %s";
                desc = "Edit";
                block = true;
                for = "unix";
              }
            ];

            play = [
              {
                run = "xdg-open %s";
                desc = "Play";
                orphan = true;
                for = "linux";
              }
              {
                run = "open %s";
                desc = "Play";
                for = "macos";
              }
            ];

            open = [
              {
                run = "xdg-open %s";
                desc = "Open";
                for = "linux";
              }
              {
                run = "open %s";
                desc = "Open";
                for = "macos";
              }
            ];

            reveal = [
              {
                run = ''clear; exiftool %s1; echo "Press enter to exit"; read _'';
                desc = "Show EXIF";
                block = true;
                for = "unix";
              }
              {
                run = "xdg-open %d1";
                desc = "Reveal";
                for = "linux";
              }
              {
                run = "open -R %s1";
                desc = "Reveal";
                for = "macos";
              }
            ];

            extract = [
              {
                run = "ouch d -y %s";
                desc = "Extract here with ouch";
                for = "unix";
              }
            ];

            # Download files when browsing a remote location, so not on the local disk
            download = [
              {
                run = "ya emit download --open %S";
                desc = "Download and open";
              }
              {
                run = "ya emit download %S";
                desc = "Download";
              }
            ];

            trash = [
              {
                run = "ya pub trash-restore --list %S";
                desc = "Restore selected files";
              }
              {
                run = "ya pub trash-empty --list %S";
                desc = "Empty trash bin";
              }
            ];
          }
          // lib.optionalAttrs isLinux {
            open-with = [
              {
                run = "${lib.getExe yaziOpenWith} %s1";
                desc = "Open with";
                block = true;
                for = "linux";
              }
            ];

            # Without a spread %s Yazi runs an opener once per selected file, and each extra
            # `yank` replaces the buffer with the hovered file alone.
            copy = [
              {
                run = "${lib.getExe yaziCopy} %s";
                desc = "Copy";
                orphan = true;
                for = "linux";
              }
            ];
            # Paste is a no-op while nothing is yanked; `: %s` only keeps it to one run.
            paste = [
              {
                run = "ya emit paste; : %s";
                desc = "Paste";
              }
            ];
            # Okular's --print opens its print dialog straight away (no viewer window) and exits afterwards.
            print = [
              {
                run = "${lib.getExe' pkgs.kdePackages.okular "okular"} --print %s1";
                desc = "Print";
                orphan = true;
                for = "linux";
              }
            ];
          }
          // {
            virustotal = [
              {
                run = virustotalRun;
                desc = "Scan with VirusTotal";
                block = true;
                for = "unix";
              }
            ];
          }
          // lib.optionalAttrs hasLocalsend {
            localsend = [
              {
                run = "localsend_app %s";
                desc = "Send with LocalSend";
                orphan = true;
                for = "linux";
              }
            ];
          }
          // lib.optionalAttrs hasTailscale {
            taildrop = [
              {
                run = "${lib.getExe yaziTaildrop} %s";
                desc = "Send with Taildrop";
                block = true;
                for = "linux";
              }
            ];
          };

          pick = {
            open_title = "Menu";
            open_origin = "hovered";
            # (x, y, width, height), anchored just below the hovered file (yazi default is [0 1 50 7])
            open_offset = [ 0 1 70 16 ];
          };

          open = {
            rules = map (rule: if builtins.isList rule.use then rule // { use = withOpenWith rule.use; } else rule) [
              {
                url = "*/"; # Directories
                use = [
                  "open"
                  "reveal"
                ];
              }
              {
                mime = "text/*"; # Text files
                use = [
                  "edit"
                  "reveal"
                ];
              }
              {
                mime = "image/*"; # Image files
                use = [
                  "open"
                  "reveal"
                ];
              }
              {
                mime = "{audio,video}/*"; # Media files
                use = [
                  "play"
                  "reveal"
                ];
              }
              {
                mime = "application/{zip,rar,7z*,tar,gzip,xz,zstd,bzip*,lzma,compress,archive,cpio,arj,xar,ms-cab*}"; # Archive files
                use = [
                  "extract"
                  "reveal"
                ];
              }
              {
                mime = "application/{json,ndjson}"; # JSON files
                use = [
                  "edit"
                  "reveal"
                ];
              }
              {
                mime = "*/javascript"; # JavaScript files
                use = [
                  "edit"
                  "reveal"
                ];
              }
              {
                mime = "inode/empty"; # Empty files
                use = [
                  "edit"
                  "reveal"
                ];
              }
              {
                mime = "vfs/{absent,stale}"; # Remote files that are not yet downloaded
                use = "download";
              }
              {
                url = "*.html"; # HTML files
                use = [
                  "edit"
                  "reveal"
                ];
              }
              {
                mime = "trash/**"; # Items inside the trash
                use = [
                  "open"
                  "trash"
                ];
              }
              {
                url = "*"; # Fallback for all other files
                use = [
                  "open"
                  "reveal"
                ];
              }
            ];
          };

          tasks = {
            # Derived from the old micro_workers 30 / macro_workers 24, i.e. 3x / 2.4x the old defaults
            # (Yazi 26.9.1 defaults: file 3, plugin 5, fetch 5, preload 2, process 5).
            file_workers = 7;
            plugin_workers = 15;
            fetch_workers = 15;
            preload_workers = 6;
            process_workers = 12;
            bizarre_retry = 5; # How many times Yazi retries a task that failed for an unexpected ("bizarre") reason before giving up
            image_alloc = 1073741824; # maximum memory (in bytes) Yazi is allowed to use for decoding images.

            image_bound = [
              20000
              20000
            ];
            suppress_preload = false; # "Preloading" reads the next file in the list before you even select it, making navigation feel instant.
          };

          plugin = {
            prepend_previewers = [
              # -- Rich Preview -- (rendered Markdown was moved to faster-piper+glow below)
              {
                url = "*.csv";
                run = "rich-preview";
              }
              {
                url = "*.rst";
                run = "rich-preview";
              }
              {
                url = "*.ipynb";
                run = "rich-preview";
              }
              {
                url = "*.json";
                run = "rich-preview";
              }
              {
                url = "*.py";
                run = "rich-preview";
              }
              {
                url = "*.java";
                run = "rich-preview";
              }
              {
                url = "*.lua";
                run = "rich-preview";
              }
              {
                url = "*.rs";
                run = "rich-preview";
              }
              {
                url = "*.html";
                run = "rich-preview";
              }
              {
                url = "*.css";
                run = "rich-preview";
              }

              # -- faster-piper --
              {
                # Rendered Markdown via glow, a more polished terminal renderer than rich-preview's.
                # glow's -s (style) flag accepts "dark"/"light" directly, matching yazi's $t exactly.
                url = "*.md";
                run = ''faster-piper -- CLICOLOR_FORCE=1 glow -w=$w -s=$t "$1"'';
              }
              {
                # Directory tree preview. Uncached piper: faster-piper keys its cache on the
                # hovered dir's mtime, which nested adds/deletes do not change.
                url = "*/";
                run = ''piper -- eza -TL=3 --color=always --icons=always --group-directories-first --no-quotes "$1"'';
              }
              {
                # Tarball listing
                url = "*.tar*";
                run = ''faster-piper --format=url -- tar tf "$1"'';
              }
              {
                # SQLite schema preview
                mime = "application/sqlite3";
                run = ''faster-piper -- sqlite3 "$1" ".schema --indent"'';
              }
            ];

            # Preload the same faster-piper commands so their previews feel instant (Option B
            # from faster-piper's README: the run command MUST be identical to its previewer).
            prepend_preloaders = [
              {
                url = "*.md";
                run = ''faster-piper -- CLICOLOR_FORCE=1 glow -w=$w -s=$t "$1"'';
              }
              {
                url = "*.tar*";
                run = ''faster-piper --format=url -- tar tf "$1"'';
              }
            ];

            # Fallback for anything nothing else handles - must come last (append, not prepend).
            append_previewers = [
              {
                url = "*";
                run = ''faster-piper -- hexyl --border=none --terminal-width=$w "$1"'';
              }
            ];
          };
        };
      } // lib.optionalAttrs (myconfig.programs.yazi.plugins.enable or false) {
        yaziPlugins.require.relative-motions = lib.mkForce {
          show_numbers = "relative";
          show_motion = true;
          enter_mode = "first";
        };
      };

      xdg.desktopEntries.yazi = lib.mkIf isNixOS {
        name = "Yazi";
        genericName = "File Manager";
        exec = "${
          pkgs.${myconfig.constants.terminal.name}
        }/bin/${myconfig.constants.terminal.name} --class yazi -e yazi";
        # The official duck, shipped by the package; an absolute path skips the icon theme lookup.
        icon = "${pkgs.yazi}/share/pixmaps/yazi.png";
        terminal = false;
        startupNotify = false;

        settings = {
          StartupWMClass = "yazi";
        };
        categories = [
          "System"
          "FileTools"
          "FileManager"
        ];
        mimeType = [ "inode/directory" ];
      };
    };
}
