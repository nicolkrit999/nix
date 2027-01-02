{ delib
, config
, inputs
, lib
, moduleSystem
, pkgs
, ...
}:
let
  # Deliberately unpinned `@latest`: a manual escape hatch, not a managed tool.
  templateAliases = {
    caitempplugins = "npx claude-code-templates@latest --plugins"; # Browse Claude Code plugin templates
    caitemphealt = "npx claude-code-templates@latest --health-check"; # Run the Claude Code health check
    caitempchat = "npx claude-code-templates@latest --chats"; # Browse Claude Code chats
    caitempanalytics = "npx claude-code-templates@latest --analytics"; # Show Claude Code usage analytics
  };

  isLinux = pkgs.stdenv.hostPlatform.isLinux;

  # lemo-opuscar: Playwright's downloaded browser and uv's Python do not run on NixOS (no nix-ld).
  hasNixBrowser = pkgs.stdenv.hostPlatform.system == "x86_64-linux";

  # libglvnd finds the GPU driver; WAYLAND_DISPLAY breaks the SwiftShader fallback.
  lemoChrome = pkgs.runCommand "lemo-chrome-headless-shell" { nativeBuildInputs = [ pkgs.makeBinaryWrapper ]; } ''
    makeWrapper ${pkgs.playwright-driver.components.chromium-headless-shell}/chrome-headless-shell-linux64/chrome-headless-shell \
      $out/bin/lemo-chrome-headless-shell \
      --unset WAYLAND_DISPLAY \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ pkgs.libglvnd ]}
  '';

  # Only python3.12 is exposed, so no clash with other Python envs. The libraries are for PyPI
  # wheels; --inherit-argv0 keeps venvs created from this wrapper working.
  lemoPython = pkgs.runCommand "lemo-python312" { nativeBuildInputs = [ pkgs.makeBinaryWrapper ]; } ''
    makeWrapper ${pkgs.python312}/bin/python3.12 $out/bin/python3.12 \
      --inherit-argv0 \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ pkgs.stdenv.cc.cc.lib pkgs.zlib ]}
  '';

  lemoPackages = [
    (lib.lowPrio pkgs.ffmpeg)
    (lib.lowPrio pkgs.git)
    pkgs.uv
  ]
  ++ lib.optional isLinux (lib.hiPrio lemoPython)
  ++ lib.optional hasNixBrowser lemoChrome;

  lemoEnv = lib.optionalAttrs hasNixBrowser {
    PLAYWRIGHT_CHROME = "${lemoChrome}/bin/lemo-chrome-headless-shell";
  };

  # The project settings only declare the plugin; Claude Code does not install it from that.
  lemoInstall = pkgs.writeShellScript "install-lemo-opuscar" ''
    export PATH=${lib.makeBinPath [ pkgs.claude-code pkgs.git pkgs.coreutils pkgs.jq ]}:$PATH
    export GIT_TERMINAL_PROMPT=0
    plugin=lemo-opuscar@lemolab

    cd "$HOME/momentary" 2>/dev/null || exit 0
    jq -e --arg p "$plugin" '.enabledPlugins[$p] == true' .claude/settings.json >/dev/null 2>&1 || exit 0

    installed=$(timeout -k 5 30 claude plugin list --json </dev/null) || exit 0
    jq -e --arg p "$plugin" --arg d "$(pwd -P)" \
      'any(.[]; .id == $p and .scope == "project" and .projectPath == $d)' \
      <<<"$installed" >/dev/null && exit 0

    known=$(timeout -k 5 30 claude plugin marketplace list --json </dev/null) || exit 0
    if ! jq -e 'any(.[]; .name == "lemolab")' <<<"$known" >/dev/null; then
      timeout -k 5 90 claude plugin marketplace add lemomo-ai/lemo-opuscar --scope project </dev/null || exit 1
    fi
    timeout -k 5 90 claude plugin install "$plugin" --scope project </dev/null
  '';
in
delib.module {
  name = "krit.programs.claude-code-personal";

  options = delib.moduleOptions {
    enable = delib.boolOption false;
    mcpSecrets = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            sopsSecret = lib.mkOption {
              type = lib.types.str;
              description = "The sops secret name (key in sops.secrets).";
            };
          };
        }
      );
      # Default for every host that does not override it (Nicol-NAS does); the
      # sops declarations on all platforms derive from this list.
      default = [
        { sopsSecret = "openrouter_api_claude_code"; }
        { sopsSecret = "claude_mcp_actual_password"; }
        { sopsSecret = "claude_mcp_actual_sync_id"; }
        { sopsSecret = "claude_mcp_actual_encryption_password"; }
        { sopsSecret = "claude_mcp_context7_api_key"; }
        { sopsSecret = "claude_mcp_openai_api_key"; }
        { sopsSecret = "claude_mcp_milvus_token"; }
        { sopsSecret = "claude_mcp_github_token"; }
        { sopsSecret = "claude_mcp_portainer_token"; }
        { sopsSecret = "claude_mcp_sparkyfitness_api_key"; }
        { sopsSecret = "claude_mcp_vikunja_token"; }
        { sopsSecret = "claude_mcp_beszel_email"; }
        { sopsSecret = "claude_mcp_beszel_password"; }
        { sopsSecret = "claude_mcp_uptime_kuma_username"; }
        { sopsSecret = "claude_mcp_uptime_kuma_password"; }
        { sopsSecret = "claude_mcp_gitea_api_key"; }
        { sopsSecret = "claude_mcp_immich_api_key"; }
        { sopsSecret = "claude_mcp_jellyfin_api_key"; }
        { sopsSecret = "claude_mcp_paperless_api_token"; }
        { sopsSecret = "claude_mcp_tailscale_oauth_client_id"; }
        { sopsSecret = "claude_mcp_tailscale_oauth_client_secret"; }
        { sopsSecret = "claude_mcp_unifi_username"; }
        { sopsSecret = "claude_mcp_unifi_password"; }
        { sopsSecret = "claude_mcp_homebox_api_key"; }
        { sopsSecret = "claude_mcp_adguard_home_username"; }
        { sopsSecret = "claude_mcp_adguard_home_password"; }
        { sopsSecret = "claude_mcp_opencloud_app_token"; }
        { sopsSecret = "claude_mcp_mealie_api_key"; }
        { sopsSecret = "claude_mcp_navidrome_username"; }
        { sopsSecret = "claude_mcp_navidrome_password"; }
        { sopsSecret = "claude_mcp_stirling_pdf_api_key"; }
        { sopsSecret = "claude_mcp_duplicati_token"; }
      ];
      description = "Names of the MCP secrets; the sops declarations are generated from this list in sops-secrets.nix, MCP launchers read the secret files themselves.";
    };
    mcpEnv = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {
        ACTUAL_SERVER_URL = "https://budget.nicolkrit.ch";
      };
      description = "Static environment variables fed to programs.claude-code.extraEnv (exported by the home-build `claude` wrapper).";
    };
  };

  myconfig.ifEnabled =
    { cfg, ... }:
    let
      hasSecret = name: lib.any (s: s.sopsSecret == name) cfg.mcpSecrets;
      secretPath = name: config.sops.secrets.${name}.path;

      # Standalone home reads the HM sops path; the key stays in env, off argv.
      mcpLaunchers = lib.optionals (moduleSystem == "home") (
        lib.optional (hasSecret "claude_mcp_context7_api_key")
          (
            pkgs.writeShellScriptBin "claude-mcp-context7" ''
              CONTEXT7_API_KEY="$(cat ${lib.escapeShellArg (secretPath "claude_mcp_context7_api_key")})"
              export CONTEXT7_API_KEY
              PATH=${pkgs.nodejs_latest}/bin:$PATH exec npx -y @upstash/context7-mcp
            ''
          )
        ++ lib.optional (hasSecret "claude_mcp_github_token") (
          pkgs.writeShellScriptBin "claude-mcp-github" ''
            AUTH_HEADER="Bearer $(cat ${lib.escapeShellArg (secretPath "claude_mcp_github_token")})"
            export AUTH_HEADER
            PATH=${pkgs.nodejs_latest}/bin:$PATH exec npx mcp-remote https://api.githubcopilot.com/mcp --header 'Authorization:''${AUTH_HEADER}'
          ''
        )
      );
    in
    {
      programs.nix-alias-browser.descriptionSources = [ ./claude-code-personal.nix ];
      programs.claude-code = {
        extraEnv = cfg.mcpEnv;
        extraPackages = mcpLaunchers ++ lib.optionals (moduleSystem == "home") lemoPackages;
        extraGitIgnores = [
          ".worker-clean-shutdown"
          "chroma-sync-state.json"
          "backfill.json"
          "telemetry.json"
          "hook-failures.json"
          "credentials.json"
          "security_warnings_*.json"
          "__pycache__/"
          "*.pyc"

          # Credentials and cache
          "**/.credentials.json"
          "**/stats-cache.json"
          "**/policy-limits.json"

          # Plugin marketplace clones, caches and counters: local regenerable state
          # (marketplaces/ are embedded git repos that can't be committed).
          "**/.claude/plugins/marketplaces/"
          "**/.claude/plugins/cache/"
          "**/.claude/plugins/blocklist.json"
          "**/.claude/plugins/install-counts-cache.json"

          # Plugin install receipts: host-local, regenerated from enabledPlugins
          # (settings.json); paths point into the ignored local cache.
          "**/.claude/plugins/installed_plugins.json"
          "**/.claude/plugins/known_marketplaces.json"

          # claude-mem: track settings.json and corpora/ only. Databases are per-host
          # (a pull must never delete or replace a live one); the rest is runtime
          # state that churns or is regenerated.
          "**/.claude-mem/*.db"
          "**/.claude-mem/*.db-wal"
          "**/.claude-mem/*.db-shm"
          "**/.claude-mem/spawn.lock"
          "**/.claude-mem/worker.pid"
          "**/.claude-mem/worker-heartbeat.json"
          "**/.claude-mem/supervisor.json"
          "**/.claude-mem/observer-health.json"
          "**/.claude-mem/observer-loss.json"
          "**/.claude-mem/auto-update-state.json"
          "**/.claude-mem/telemetry*.json"
          "**/.claude-mem/RULES-AND-TOOLS.md"
          "**/.claude-mem/logs/"
          "**/.claude-mem/run/"
          "**/.claude-mem/runtime/"
          "**/.claude-mem/state/"
          "**/.claude-mem/work-view/"
          "**/.claude-mem/year-in-review/"
          "**/.claude-mem/backups/"
          "**/.claude-mem/observer-sessions/"
          "**/.claude-mem/.*"
          "**/.claude-mem/*.marker"

          # context-mode: track only content/*.db and sessions/*.db; the rest is
          # runtime/transient (insight-cache is a 379M node_modules+build).
          "**/.claude/context-mode/insight-cache/"
          "**/.claude/context-mode/**/*.db-wal"
          "**/.claude/context-mode/**/*.db-shm"
          "**/.claude/context-mode/sessions/stats-pid-*.json"
          "**/.claude/context-mode/sessions/*-events.md"
          "**/.claude/context-mode/*.log"

          # Cache of the account's Anthropic skills, re-synced by the client on every host.
          "**/.claude/skills/synced/"

          # Per-project data is host-specific (transcripts, subagents/, workflows/,
          # tool-results/, observer sessions); only the per-project memory is tracked.
          "**/.claude/projects/*/*"
          "!**/.claude/projects/*/memory"
          "!**/.claude/projects/*/memory/**"

          # Last on purpose: the memory re-include above would otherwise win for a
          # settings.local.json that sits inside a tracked memory dir.
          "settings.local.json"
        ];
        extraShellAliases = templateAliases;
      };
    };

  # NixOS hosts set the variable system-wide; this covers the standalone home host.
  home.ifEnabled = { myconfig, ... }: {
    home.sessionVariables = lib.optionalAttrs (moduleSystem == "home") lemoEnv;

    home.activation.installLemoOpuscar = lib.mkIf myconfig.programs.claude-code.enable
      (inputs.home-manager.lib.hm.dag.entryAfter [ "linkGeneration" "linkMomentaryClaudeSettings" ] ''
        run ${lemoInstall} || warnEcho "lemo-opuscar not installed (offline?); the next activation retries"
      '');
  };

  nixos.ifEnabled = {
    environment.systemPackages = lemoPackages;
    environment.sessionVariables = lemoEnv;
  };

  darwin.ifEnabled = {
    environment.systemPackages = lemoPackages;
  };
}
