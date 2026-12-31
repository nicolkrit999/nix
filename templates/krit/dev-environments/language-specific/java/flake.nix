{
  description = "A Nix-flake-based Java development environment";

  inputs.nixpkgs.url = "https://flakehub.com/f/NixOS/nixpkgs/0.1";

  outputs =
    { ... }@inputs:

    let
      latestVersion = 27; # shell `default`: the newest JDK, bumped on each release
      pinnedVersion = 25; # shell `jdk25`: fixed, nvim-java's jdtls accepts JDK 21-25

      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      mkOverlay =
        javaVersion: _final: prev:
        let
          jdk = prev."jdk${toString javaVersion}";
        in
        {
          inherit jdk;
          maven = prev.maven.override { jdk_headless = jdk; };
          # Gradle 9 on the selected JDK
          gradle = prev.gradle_9.override { java = jdk; };
          lombok = prev.lombok.override { inherit jdk; };
        };

      pkgsFor =
        system: javaVersion:
        import inputs.nixpkgs {
          inherit system;
          config.allowUnfree = true;
          overlays = [ (mkOverlay javaVersion) ];
        };

      mkJavaShell =
        pkgs:
        pkgs.mkShellNoCC {
          JAVA_HOME = "${pkgs.jdk.home}";

          # Exported as a real variable (not only in shellHook) so
          # `nix print-dev-env --json` exposes it to non-shell consumers.
          env.JAVA_TOOL_OPTIONS = "-javaagent:${pkgs.lombok}/share/java/lombok.jar";

          packages = with pkgs; [
            jdk
            gradle
            maven
            lombok

            (writeShellScriptBin "rebuildmvn" ''
              exec mvn clean install "$@"
            '')

            # Generates Javadoc for the current project: auto-detects source roots
            # (Maven/Gradle layout, multi-module, plain src/, or loose files),
            # resolves the classpath, runs delombok when Lombok is used.
            # Usage: create-javadoc [extra javadoc options]   (output: target/javadoc)
            (writeShellScriptBin "create-javadoc" ''
              set -euo pipefail
              out="target/javadoc"
              excl=(-not -path '*/test/*' -not -path '*/target/*' -not -path '*/build/*' -not -path '*/.direnv/*' -not -path '*/.git/*' -not -name module-info.java)

              # 1. Source roots
              roots=()
              if [ -d src/main/java ]; then
                roots=(src/main/java)
              else
                while IFS= read -r d; do roots+=("$d"); done < <(find . -type d -path '*/src/main/java' -not -path '*/target/*' -not -path '*/build/*' | sort)
              fi
              if [ "''${#roots[@]}" -eq 0 ]; then
                if [ -d src ]; then roots=(src); else roots=(.); fi
              fi
              echo "Source roots: ''${roots[*]}"

              # 2. Lombok: javadoc cannot see generated members, so delombok first
              if grep -rlqE '^import lombok' --include='*.java' "''${roots[@]}" 2>/dev/null; then
                echo "Lombok detected: running delombok"
                rm -rf target/delombok
                i=0; newroots=()
                for r in "''${roots[@]}"; do
                  i=$((i + 1))
                  env -u JAVA_TOOL_OPTIONS java -jar ${pkgs.lombok}/share/java/lombok.jar delombok "$r" -d "target/delombok/$i" --encoding=UTF-8
                  newroots+=("target/delombok/$i")
                done
                roots=("''${newroots[@]}")
              fi

              # 3. Source files (tests, build output and module-info excluded)
              files="$(mktemp)"
              cpfile="$(mktemp)"
              trap 'rm -f "$files" "$cpfile"' EXIT
              find "''${roots[@]}" -name '*.java' "''${excl[@]}" | sort > "$files"
              if [ ! -s "$files" ]; then echo "No .java files found" >&2; exit 1; fi
              echo "Files: $(wc -l < "$files")"

              # 4. Classpath: Maven deps, lib/*.jar, compiled classes
              cp=""
              if [ -f pom.xml ]; then
                if env -u JAVA_TOOL_OPTIONS mvn -q -B dependency:build-classpath -Dmdep.outputFile="$cpfile" >/dev/null 2>&1; then
                  cp="$(cat "$cpfile")"
                else
                  echo "warning: could not resolve Maven classpath (offline?), continuing without it" >&2
                fi
              fi
              if [ -d lib ]; then
                libs="$(find lib -name '*.jar' | paste -sd: -)"
                [ -n "$libs" ] && cp="''${cp:+$cp:}$libs"
              fi

              cpargs=()
              [ -n "$cp" ] && cpargs=(-classpath "$cp")

              # 5. Run (-Xdoclint:none: malformed comments must not abort generation)
              rm -rf "$out"
              env -u JAVA_TOOL_OPTIONS javadoc -private -encoding UTF-8 -docencoding UTF-8 -charset UTF-8 \
                -quiet -Xdoclint:none -d "$out" "''${cpargs[@]}" "$@" @"$files"
              echo "Javadoc: $out/index.html"
            '')

            # User Tools
            google-java-format
            gcc
            ncurses
            patchelf
            zlib
            nodejs
            visualvm

            # LSP & IDE Support
            jdt-language-server
            jetbrains.idea

            # DAP / Debugging / Testing (VSCode Extensions for Neovim)
            vscode-extensions.vscjava.vscode-java-debug
            vscode-extensions.vscjava.vscode-java-test
          ];

          shellHook = ''
            # 1. Lombok agent: set via env.JAVA_TOOL_OPTIONS above

            # The setup hooks put the lombok jar on CLASSPATH, which drops java's
            # implicit "." : add it back so `javac Foo.java && java Foo` works
            export CLASSPATH=".''${CLASSPATH:+:$CLASSPATH}"

            # 2. HIDE the tools inside .direnv so Git never sees them
            #    We use .direnv/tools because .direnv is already ignored.
            mkdir -p .direnv/tools
            ln -sfn ${pkgs.jdt-language-server} ./.direnv/tools/jdtls

            # 3. Setup Debugger & Test Extensions for Neovim (nvim-java)
            #    (These are already hidden in ~/.local/share, so they are fine)
            NVIM_PACKAGES="$HOME/.local/share/nvim/nvim-java/packages"
            mkdir -p "$NVIM_PACKAGES/java-debug-adapter"
            mkdir -p "$NVIM_PACKAGES/java-test"

            # Link vscode-java-debug
            ln -sfn "${pkgs.vscode-extensions.vscjava.vscode-java-debug}/share/vscode/extensions/vscjava.vscode-java-debug" \
                  "$NVIM_PACKAGES/java-debug-adapter/extension"

            # Link vscode-java-test
            ln -sfn "${pkgs.vscode-extensions.vscjava.vscode-java-test}/share/vscode/extensions/vscjava.vscode-java-test" \
                  "$NVIM_PACKAGES/java-test/extension"

            echo "✅ JDTLS and DAP Extensions linked (Hidden in .direnv)"

            # --- dev-env status banner (self-contained; removes itself in check_done) ---
            check_begin() { # check_begin <env name> <system>
              __de_ok=0 __de_total=0 __de_missing="" __de_g="" __de_r="" __de_y="" __de_b="" __de_n=""
              if [ -t 1 ] && [ -z "''${NO_COLOR:-}" ]; then
                __de_g='\033[0;32m' __de_r='\033[0;31m' __de_y='\033[0;33m' __de_b='\033[1m' __de_n='\033[0m'
              fi
              __de_name="$1"
              printf '\n%b🚀 %s%b  (%s)\n' "$__de_b" "$1" "$__de_n" "$2"
              printf -- '------------------------------------------------------------\n'
            }
            check() { # check <label> "<version cmd>" ["<alternate cmd>" ...]
              local label="$1" cmd out ver rc
              shift
              __de_total=$((__de_total + 1))
              for cmd in "$@"; do
                command -v "''${cmd%% *}" >/dev/null 2>&1 || continue
                if [ -n "''${DIRENV_IN_ENVRC:-}" ]; then # running every tool delays each direnv load
                  __de_ok=$((__de_ok + 1))
                  printf "  %b✅ %-20s%b %s\n" "$__de_g" "$label" "$__de_n" "installed"
                  return 0
                fi
                out=$(eval "$cmd" 2>/dev/null </dev/null); rc=$?
                ver=$(printf '%s\n' "$out" | head -n 3 | grep -oE '[0-9]+(\.[0-9]+)+' | head -n 1)
                if [ -z "$out" ]; then # stdout empty: the version may be on stderr (java -version)
                  out=$(eval "$cmd" 2>&1 </dev/null)
                  ver=$(printf '%s\n' "$out" | head -n 3 | grep -oE '[0-9]+(\.[0-9]+)+' | head -n 1)
                fi
                __de_ok=$((__de_ok + 1))
                if [ -n "$ver" ]; then
                  printf "  %b✅ %-20s%b %s\n" "$__de_g" "$label" "$__de_n" "$ver"
                elif [ "$rc" -eq 0 ]; then
                  printf "  %b✅ %-20s%b %s\n" "$__de_g" "$label" "$__de_n" "installed"
                else
                  printf "  %b⚠️  %-20s%b %s\n" "$__de_y" "$label" "$__de_n" "installed (version unknown)"
                fi
                return 0
              done
              __de_missing="$__de_missing''${__de_missing:+, }$label"
              printf "  %b❌ %-20s%b %s\n" "$__de_r" "$label" "$__de_n" "not found"
              return 0
            }
            check_section() { printf '%b%s%b\n' "$__de_b" "$1" "$__de_n"; }
            check_done() {
              printf -- '------------------------------------------------------------\n'
              if [ -z "$__de_missing" ]; then
                printf "%b✅ %s ready: %s/%s tools%b\n\n" "$__de_g" "$__de_name" "$__de_ok" "$__de_total" "$__de_n"
              else
                printf "%b⚠️  %s incomplete (%s/%s): missing %s%b\n\n" "$__de_y" "$__de_name" "$__de_ok" "$__de_total" "$__de_missing" "$__de_n"
              fi
              unset -f check_begin check check_section check_done
              unset __de_ok __de_total __de_missing __de_name __de_g __de_r __de_y __de_b __de_n
            }

            check_begin "Java" "${pkgs.stdenv.hostPlatform.system}"
            check "JDK"        "env -u JAVA_TOOL_OPTIONS java -version"
            check "Gradle"     "env -u JAVA_TOOL_OPTIONS gradle --version"
            check "Maven"      "env -u JAVA_TOOL_OPTIONS mvn --version"
            check "Lombok"     "[ -f ${pkgs.lombok}/share/java/lombok.jar ] && echo installed"
            check "GCC"        "gcc --version"
            check "Node.js"    "node --version"
            check "patchelf"   "patchelf --version"
            check "google-java-format" "env -u JAVA_TOOL_OPTIONS google-java-format --version"
            check "jdtls"      "command -v jdtls >/dev/null && echo installed"
            check_done
          '';
        };
    in
    {
      overlays.default = mkOverlay latestVersion;

      devShells = inputs.nixpkgs.lib.genAttrs supportedSystems (system: {
        default = mkJavaShell (pkgsFor system latestVersion);
        jdk25 = mkJavaShell (pkgsFor system pinnedVersion);
      });
    };
}
