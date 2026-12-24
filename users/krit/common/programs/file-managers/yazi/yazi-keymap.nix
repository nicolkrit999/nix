{ delib
, lib
, pkgs
, ...
}:
let
  ordinals = [
    "first"
    "second"
    "third"
    "fourth"
    "fifth"
    "sixth"
    "seventh"
    "eighth"
    "ninth"
  ];

  tabSwitch = lib.genList
    (i: {
      on = [ "t" (toString (i + 1)) ];
      run = "tab_switch ${toString i}";
      desc = "Switch to ${builtins.elemAt ordinals i} tab";
    })
    9;

  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
in
delib.module {
  name = "krit.programs.yazi";

  options = delib.moduleOptions {
    goToExclude = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Second keys of the default `g` go-to bindings to drop (for example `M` removes `gM`).";
    };
    goToExtra = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      default = [ ];
      description = "Additional `g` go-to chords (attrs with on, run, desc) appended after the default go-to bindings.";
    };
  };

  home.ifEnabled =
    { myconfig, cfg, ... }:
    let
      goToDefaults = [
        {
          on = [
            "g"
            "c"
          ];
          run = "cd ~/.config";
          desc = "Go ~/.config";
        }
        {
          on = [
            "g"
            "D"
          ];
          run = "cd ~/Downloads";
          desc = "Go ~/Downloads";
        }
        {
          on = [
            "g"
            "d"
          ];
          run = "cd ~/Documents";
          desc = "Go ~/Documents";
        }
        {
          on = [
            "g"
            "n"
          ];
          run = "cd ~/${myconfig.constants.flakeDir}";
          desc = "Go ~/${myconfig.constants.flakeDir}";
        }
        {
          on = [
            "g"
            "p"
          ];
          run = "cd ~/Pictures";
          desc = "Go ~/Pictures";
        }
        {
          on = [
            "g"
            "P"
          ];
          run = "cd ~/${myconfig.constants.flakeDir}/templates/krit/dev-environments";
          desc = "Go nix dev-environments";
        }
        {
          on = [
            "g"
            "v"
          ];
          run = "cd ~/Videos";
          desc = "Go ~/Videos";
        }
        {
          on = [
            "g"
            "."
          ];
          run = "cd ~/dotfiles";
          desc = "Go ~/dotfiles";
        }
        {
          on = [
            "g"
            "t"
          ];
          run = if isDarwin then "plugin trash" else "cd ~/.local/share/Trash/files";
          desc = "Go to Trash";
        }
        {
          on = [
            "g"
            "M"
          ];
          run = if isDarwin then "cd /Volumes" else "cd /mnt";
          desc = "Go to the mountpoints";
        }
        {
          on = [
            "g"
            "m"
          ];
          run = "cd ~/momentary";
          desc = "Go to the momentary";
        }
      ] ++ lib.optionals (!isDarwin) [
        # Two "g r" chords: with only one, yazi fires it on "r".
        {
          on = [
            "g"
            "r"
            "m"
          ];
          run = "cd /run/media";
          desc = "Go to /run/media";
        }
        {
          on = [
            "g"
            "r"
            "k"
          ];
          run = "cd /run/media/${myconfig.constants.user}";
          desc = "Go to /run/media/${myconfig.constants.user}";
        }
      ];
      goToKeymap =
        lib.filter (chord: !(lib.elem (lib.elemAt chord.on 1) cfg.goToExclude)) goToDefaults
        ++ cfg.goToExtra;
    in
    {
      # `mk` creates its arguments after the shell has brace-expanded them:
      # a trailing "/" makes a directory, anything else a file (parents are
      # created, existing files are left untouched).
      home.packages = [
        (pkgs.writeShellScriptBin "mk" ''
          for p in "$@"; do
            case "$p" in
              */) mkdir -p -- "$p" ;;
              *) mkdir -p -- "$(dirname -- "$p")" && touch -- "$p" ;;
            esac
          done
        '')
      ];

      programs.yazi.keymap = {
        # S = shift, C = control, A = alt
        mgr.prepend_keymap = [
          {
            on = [
              "m"
              "d"
            ];
            run = "linemode custom_metadata";
            desc = "Linemode: default";
          }

          # Plugins submenu ('u'); z/Z (fzf/zoxide) and d (smart-remove) stay
          # top-level because two-key latency isn't worth it for them.
          {
            on = [
              "u"
              "c"
            ];
            run = "plugin ouch";
            desc = "Compress with ouch";
          }
          {
            on = [
              "u"
              "n"
            ];
            run = "plugin relative-motions";
            desc = "📍 Trigger Relative Motion (then type number+dir)";
          }
          {
            on = [
              "u"
              "b"
            ];
            run = "plugin recycle-bin -- open";
            desc = "Open Recycle Bin";
          }
          {
            on = [
              "u"
              "r"
            ];
            run = "plugin recycle-bin -- restore";
            desc = "Restore selected files from Trash";
          }
          {
            on = [
              "u"
              "e"
            ];
            run = "plugin recycle-bin -- empty";
            desc = "Empty the entire Trash";
          }
          {
            on = [
              "u"
              "y"
            ];
            run = "plugin copy-file-contents -- multi";
            desc = "Copy file contents with path headers and code fences";
          }
          {
            on = [
              "u"
              "Y"
            ];
            run = "plugin copy-file-contents -- plain";
            desc = "Copy file contents (plain)";
          }
          {
            on = [
              "u"
              "D"
            ];
            run = "plugin recycle-bin -- emptyDays";
            desc = "Empty Trash older than X days";
          }

          # faster-piper preview scrolling (Alt-modified, no conflicts)
          {
            on = [ "<A-Up>" ];
            run = "seek -1";
            desc = "Scroll preview up";
          }
          {
            on = [ "<A-Down>" ];
            run = "seek +1";
            desc = "Scroll preview down";
          }
          {
            on = [ "<A-PageUp>" ];
            run = "seek -15";
            desc = "Scroll preview page up";
          }
          {
            on = [ "<A-PageDown>" ];
            run = "seek +15";
            desc = "Scroll preview page down";
          }
          {
            on = [ "<A-Home>" ];
            run = "seek -10000";
            desc = "Scroll preview to the top";
          }
          {
            on = [ "<A-End>" ];
            run = "seek +10000";
            desc = "Scroll preview to the bottom";
          }
          {
            on = [ "<Esc>" ];
            run = [
              "unyank"
              "toggle_all --state=off"
              "escape"
            ];
            desc = "Clear selection, clipboard, and cancel search";
          }
          {
            on = [ "k" ];
            run = "arrow prev";
            desc = "Previous file (wrapping)";
          }
          {
            on = [ "K" ];
            run = "arrow -5";
            desc = "Move up five files";
          }
          {
            on = [ "j" ];
            run = "arrow next";
            desc = "Next file (wrapping)";
          }
          {
            on = [ "J" ];
            run = "arrow 5";
            desc = "Move down five files";
          }
          {
            on = [ "<Up>" ];
            run = "arrow prev";
            desc = "Previous file (wrapping)";
          }
          {
            on = [ "<S-Up>" ];
            run = "arrow -5";
            desc = "Move up five files";
          }
          {
            on = [ "<Down>" ];
            run = "arrow next";
            desc = "Next file (wrapping)";
          }
          {
            on = [ "<S-Down>" ];
            run = "arrow 5";
            desc = "Move down five files";
          }
          {
            on = [ "<Enter>" ];
            run = "plugin smart-enter";
            desc = "Enter directory or open file";
          }
          {
            on = [ "l" ];
            run = "plugin smart-enter";
            desc = "Enter directory or open file";
          }
          {
            on = [ "<Right>" ];
            run = "plugin smart-enter";
            desc = "Enter directory or open file";
          }
          {
            on = [ "f" ];
            run = "plugin smart-filter";
            desc = "Smart filter";
          }
          {
            on = [ "P" ];
            run = "paste --force";
            desc = "Paste yanked files (overwrite)";
          }
          {
            on = [ "d" ];
            run = "plugin smart-remove";
            desc = "Trash selected files (NAS-aware)";
          }
          {
            on = [ "A" ];
            run = "shell 'mk ' --interactive --cursor=3";
            desc = "Create files/dirs (brace expansion; trailing / = dir)";
          }
          {
            on = [ "s" ];
            run = "search fd";
            desc = "Search files by name via fd";
          }
          {
            on = [ "S" ];
            run = "search rg";
            desc = "Search files by content via ripgrep";
          }
        ] ++ goToKeymap ++ [
          {
            on = [
              "t"
              "c"
            ];
            run = "tab_create --current";
            desc = "Create a new tab with CWD";
          }
          {
            on = [
              "t"
              "d"
            ];
            run = "tab_close";
            desc = "Close the current tab";
          }
        ]
        ++ tabSwitch
        ++ [
          {
            on = [ "[" ];
            run = "tab_switch -1 --relative";
            desc = "Switch to previous tab (Left)";
          }
          {
            on = [ "]" ];
            run = "tab_switch 1 --relative";
            desc = "Switch to next tab (Right)";
          }
        ]
        ++ lib.optionals (!isDarwin) [
          {
            on = [
              "u"
              "u"
            ];
            run = "plugin safe-eject";
            desc = "Eject removable drive";
          }
        ];

        tasks.prepend_keymap = [
          {
            on = [ "k" ];
            run = "arrow -1";
            desc = "Previous task";
          }
          {
            on = [ "j" ];
            run = "arrow 1";
            desc = "Next task";
          }
        ];

        input.prepend_keymap = [
          {
            on = [ "<Backspace>" ];
            run = "backspace";
            desc = "Delete character";
          }
        ];
      };
    };
}
