{ delib
, lib
, moduleSystem
, ...
}:
delib.module {
  name = "programs.fish";
  myconfig.always.programs.nix-alias-browser.descriptionSources = [ ./fish.nix ];

  home.always =
    { myconfig, ... }:
    let
      fastfetchEnabled = myconfig.programs.fastfetch.enable;
      splashCmd = myconfig.programs.fastfetch.splashCommand;
      currentShell = myconfig.constants.shell;
      fzfEnabled = myconfig.programs.fzf.enable;
      isNixOS = moduleSystem == "nixos";
      isDarwin = moduleSystem == "darwin";
    in
    lib.mkIf (currentShell == "fish") {
      programs.fish = {
        enable = true;

        interactiveShellInit =
          lib.optionalString isNixOS ''
            # SETUID WRAPPERS FIRST ON PATH
            if test -d /run/wrappers/bin
              set -gx PATH /run/wrappers/bin (string match -v -- /run/wrappers/bin $PATH)
            end

          ''
          + ''
            # TMUX AUTOSTART (GUI only on NixOS, always on Darwin)
            ${if isDarwin then ''
              if command -v tmux > /dev/null
                and status is-interactive
                and not set -q TMUX
                and not set -q NVIM
                and not set -q HERDR_PANE_ID
                and not set -q HC_TERMINAL_ID
                exec tmux new-session -A -s main
              end
            '' else ''
              if command -v tmux > /dev/null; and not set -q TMUX; and not set -q NVIM; and not set -q HERDR_PANE_ID; and not set -q HC_TERMINAL_ID; and set -q DISPLAY
                tmux new-session -A -s main
              end
            ''}

            # Disable greeting
            set -g fish_greeting
          ''
          + lib.optionalString fzfEnabled ''

            # FZF keybindings
            bind --erase --all alt-c
            bind ctrl-g fzf-cd-widget
          ''
          + lib.optionalString isNixOS ''
            # FIX HYPRLAND SOCKET
            # newest instance wins; builtins only, this runs in every shell
            set -l newest 0
            set -l socket_path
            for s in /run/user/$EUID/hypr/*/.socket.sock
              set -l mtime (path mtime -- $s)
              if test $mtime -ge $newest
                set newest $mtime
                set socket_path $s
              end
            end
            if test -n "$socket_path"
              set -gx HYPRLAND_INSTANCE_SIGNATURE (path basename (path dirname $socket_path))
            end

            # UWSM STARTUP
            if test (tty) = "/dev/tty1"
                and test -z "$DISPLAY"
                and test -z "$WAYLAND_DISPLAY"

                if command -v uwsm > /dev/null
                    and uwsm check may-start > /dev/null
                    and uwsm select

                    exec systemd-cat -t uwsm_start uwsm start default
                end
            end
          ''
          + lib.optionalString fastfetchEnabled ''

            # STARTUP SPLASH
            if status is-interactive
              and begin
                set -q TMUX
                or set -q HERDR_PANE_ID
                or set -q HC_TERMINAL_ID
                or not command -v tmux > /dev/null
                ${lib.optionalString (!isDarwin) "or not set -q DISPLAY"}
              end
              ${splashCmd}
            end
          '';

        shellAliases = {
          nd = "nextd"; # Next directory in history
          pd = "prevd"; # Previous directory in history
        };

        functions = {
          fish_user_key_bindings = ''
            if functions -q fzf_key_bindings
              fzf_key_bindings
            end
          ''
          + lib.optionalString fzfEnabled ''

            bind ctrl-g fzf-cd-widget

            bind --erase --all alt-c
          '';
        };
      };
    };
}
