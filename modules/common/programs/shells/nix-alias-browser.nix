{ delib, inputs, lib, pkgs, ... }:
let
  browser = inputs.nix-alias-browser.packages.${pkgs.stdenv.hostPlatform.system}.default;

  headerRe = "[[:space:]]*# --- (.*) ---[[:space:]]*";
  aliasRe = "[[:space:]]*\"?([^\" ]+)\"? = .*;[[:space:]]*# (.*)";

  parseSource = text:
    (lib.foldl'
      (acc: line:
        let
          h = builtins.match headerRe line;
          a = builtins.match aliasRe line;
        in
        if h != null then acc // { category = lib.head (builtins.match "([^(]*[^ (])( \\(.*\\))?" (lib.head h)); }
        else if a != null && !(acc.found ? ${lib.head a}) then
          acc // {
            found = acc.found // {
              ${lib.head a} = { description = lib.elemAt a 1; inherit (acc) category; };
            };
          }
        else acc)
      { category = "Other"; found = { }; }
      (lib.splitString "\n" text)).found;

  escape = builtins.replaceStrings
    [ "\\" "\"" "\${" "\n" "\t" "\r" ]
    [ "\\\\" "\\\"" "\\\${" "\\n" "\\t" "\\r" ];

  validName = n: builtins.match "[A-Za-z0-9_.+:@%/-]+" n != null;

  render = { aliases, descriptions, ghAliases ? { }, gitAliases ? { } }:
    let
      usable = lib.filterAttrs (n: v: validName n && builtins.isString v && v != "") aliases;
      skipped = lib.filter (n: !(usable ? ${n})) (lib.attrNames aliases);
      meta = n: descriptions.${n} or { description = ""; category = "Other"; };
      byCategory = lib.groupBy (n: (meta n).category) (lib.attrNames usable);
      line = n:
        let d = (meta n).description; in
        "    \"${n}\" = \"${escape usable.${n}}\";${lib.optionalString (d != "") " # ${d}"}";
      section = c: "\n    # --- ${c} ---\n" + lib.concatMapStringsSep "\n" line byCategory.${c};
      # git / gh aliases are emitted as their own options so the browser lists them with the same description comments.
      nativeBlock = path: attrs:
        lib.optionalString (attrs != { }) (
          "  ${path} = {\n"
          + lib.concatMapStringsSep "\n"
            (n:
              let d = (meta n).description; in
              "    \"${n}\" = \"${escape attrs.${n}}\";${lib.optionalString (d != "") " # ${d}"}")
            (lib.attrNames attrs)
          + "\n  };\n"
        );
    in
    ''
      # Generated: the evaluated aliases of the active shell (nix-alias-browser input).
      ${lib.optionalString (skipped != [ ]) "# Not representable, skipped: ${lib.replaceStrings [ "\n" ] [ " " ] (lib.concatStringsSep ", " skipped)}\n"}{
        home.shellAliases = {${lib.concatMapStrings section (lib.attrNames byCategory)}
        };
      ${nativeBlock "programs.gh.settings.aliases" ghAliases}${nativeBlock "programs.git.settings.alias" gitAliases}}
    '';
in
delib.module {
  name = "programs.nix-alias-browser";
  options = with delib; moduleOptions {
    enable = boolOption false;
    descriptionSources = description (listOfOption lib.types.path [ ]) "Nix files whose `name = \"...\"; # description` lines and `# --- category ---` headers supply the descriptions/categories of the generated alias list.";
  };

  myconfig.ifEnabled.programs.nix-alias-browser.descriptionSources = [ ./nix-alias-browser.nix ./shell-aliases.nix ];

  home.always = { cfg, myconfig, ... }: {
    imports = [
      ({ config, lib, ... }:
        let
          shell = myconfig.constants.shell;
          aliases = config.home.shellAliases
            // config.programs.${shell}.shellAliases
            // lib.optionalAttrs (shell == "fish")
            (lib.filterAttrs (_: builtins.isString) config.programs.fish.shellAbbrs);
          strAttrs = lib.filterAttrs (_: builtins.isString);
          ghAliases = strAttrs (config.programs.gh.settings.aliases or { });
          gitAliases = strAttrs (config.programs.git.settings.alias or { });
          descriptions = lib.foldl' (acc: f: parseSource (builtins.readFile f) // acc) { } cfg.descriptionSources;
          shellNames = lib.attrNames (lib.filterAttrs (n: v: validName n && builtins.isString v && v != "") aliases);
          undescribed = lib.filter (n: (descriptions.${n} or { description = ""; }).description == "") (shellNames ++ lib.attrNames ghAliases ++ lib.attrNames gitAliases);
          aliasFile = "${config.xdg.configHome}/nix-alias-browser/aliases.nix";
          # The browser's own cache; its descriptions would override the ones in Nix.
          storeFile = "${config.xdg.configHome}/nix-alias-browser.toml";
          wrapped = pkgs.symlinkJoin {
            name = "nix-alias-browser-${browser.version or "wrapped"}";
            paths = [ browser ];
            nativeBuildInputs = [ pkgs.makeWrapper ];
            postBuild = "wrapProgram $out/bin/nix-alias-browser --add-flags '-nix ${aliasFile} -config ${storeFile}'";
            meta = (browser.meta or { }) // { mainProgram = "nix-alias-browser"; };
          };
        in
        {
          config = lib.mkIf cfg.enable {
            home.packages = [ wrapped ];
            # Runs on every boot and rebuild; the next launch regenerates the file.
            home.activation.resetAliasBrowserStore = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              run rm -f ${lib.escapeShellArg storeFile}
            '';
            xdg.configFile."nix-alias-browser/aliases.nix".text = render { inherit aliases descriptions ghAliases gitAliases; };
            # Every alias the browser can show must carry a description (trailing `# comment` in a registered source file).
            assertions = [{
              assertion = undescribed == [ ];
              message = "nix-alias-browser: aliases without a description (add a trailing `# comment` and register the file in programs.nix-alias-browser.descriptionSources): ${lib.concatStringsSep ", " undescribed}";
            }];
          };
        })
    ];
  };

  home.ifEnabled =
    { myconfig, ... }:
    let
      currentShell = myconfig.constants.shell;
    in
    {
      home.shellAliases = {
        nab = "nix-alias-browser"; # Open the alias browser
      };

      programs = {
        bash.initExtra = lib.mkIf (currentShell == "bash") (lib.mkAfter ''
          nix-alias-browser() {
            local tmp cmd
            tmp=$(mktemp)
            command nix-alias-browser -out "$tmp" "$@"
            if [[ -s $tmp ]]; then
              read -r -e -i "$(<"$tmp")" -p '$ ' cmd && history -s -- "$cmd" && eval -- "$cmd"
            fi
            rm -f "$tmp"
          }
          __nix_alias_browser_widget() {
            local tmp
            tmp=$(mktemp)
            command nix-alias-browser -out "$tmp" </dev/tty >/dev/tty
            [[ -s $tmp ]] && READLINE_LINE=$(<"$tmp") READLINE_POINT=''${#READLINE_LINE}
            rm -f "$tmp"
          }
          bind -x '"\ej": __nix_alias_browser_widget'
        '');

        zsh.initContent = lib.mkIf (currentShell == "zsh") (lib.mkAfter ''
          nix-alias-browser() {
            local tmp=$(mktemp)
            command nix-alias-browser -out "$tmp" "$@"
            [[ -s $tmp ]] && print -z -- "$(<$tmp)"
            rm -f "$tmp"
          }
          __nix_alias_browser_widget() {
            local tmp=$(mktemp)
            command nix-alias-browser -out "$tmp" </dev/tty >/dev/tty
            if [[ -s $tmp ]]; then
              BUFFER="$(<$tmp)"
              CURSOR=''${#BUFFER}
            fi
            rm -f "$tmp"
            zle reset-prompt
          }
          zle -N __nix_alias_browser_widget
          bindkey '^[j' __nix_alias_browser_widget
        '');

        fish.interactiveShellInit = lib.mkIf (currentShell == "fish") (lib.mkAfter ''
          function __nix_alias_browser_widget
              set -l tmp (mktemp)
              command nix-alias-browser -out $tmp </dev/tty >/dev/tty
              if test -s $tmp
                  commandline -r -- (string collect < $tmp)
              end
              rm -f $tmp
              commandline -f repaint
          end
          function nix-alias-browser
              set -l tmp (mktemp)
              command nix-alias-browser -out $tmp $argv
              if test -s $tmp
                  commandline -r -- (string collect < $tmp)
              end
              rm -f $tmp
              commandline -f repaint
          end
          function __nix_alias_browser_bind --on-event fish_prompt
              bind alt-j __nix_alias_browser_widget
              functions -e __nix_alias_browser_bind
          end
        '');
      };
    };
}
