{ delib, pkgs, lib, ... }:
let
  version = "0.47.0";

  wheelSrc = {
    "x86_64-linux" = {
      url = "https://files.pythonhosted.org/packages/36/a3/2dc2d0dce9c7d56445524e3664e9b2e6fdf4baff80a6850384ac4f9e199e/headroom_ai-${version}-cp310-abi3-manylinux_2_28_x86_64.whl";
      hash = "sha256-ETa2cd2xrdtpWIV590M3vlRNmsLiB9PeRuKIkW4WUNI=";
    };
    "aarch64-linux" = {
      url = "https://files.pythonhosted.org/packages/44/5a/40fdbfdbc455816003ab98f8d9f8334932d72b9b73124650327fbbf441bd/headroom_ai-${version}-cp310-abi3-manylinux_2_28_aarch64.whl";
      hash = "sha256-ZdUq9+o51CsEtI36t5eXR07xbtw5jwNQE7pbTqQ6IeM=";
    };
    "aarch64-darwin" = {
      url = "https://files.pythonhosted.org/packages/2f/18/53dcd0a12246d012cc10e7ceab186b3144fc8e2e790cb968a3278b0c2a84/headroom_ai-${version}-cp310-abi3-macosx_11_0_arm64.whl";
      hash = "sha256-3Eqf00lD2oP8RoYS1ASNsZwQLlYEp/gcnqpCqg+/T6s=";
    };
  };

  currentSystem = pkgs.stdenv.hostPlatform.system;

  headroom-pkg = pkgs.python3.pkgs.buildPythonPackage {
    pname = "headroom-ai";
    inherit version;
    format = "wheel";

    src = pkgs.fetchurl {
      url = wheelSrc.${currentSystem}.url;
      hash = wheelSrc.${currentSystem}.hash;
    };

    nativeBuildInputs = lib.optionals pkgs.stdenv.hostPlatform.isLinux [
      pkgs.autoPatchelfHook
    ];

    buildInputs = lib.optionals pkgs.stdenv.hostPlatform.isLinux (with pkgs; [
      stdenv.cc.cc.lib
      zlib
    ]);

    propagatedBuildInputs = with pkgs.python3Packages; [
      # base
      click
      filelock
      litellm
      opentelemetry-api
      pydantic
      pyyaml
      rich
      tiktoken
      tomlkit
      truststore

      # proxy
      fastapi
      h2
      httpx
      magika
      mcp
      onnxruntime
      openai
      orjson
      python-socks
      sqlite-vec
      transformers
      uvicorn
      watchdog
      websockets
      zstandard
    ];

    dontCheckRuntimeDeps = true;
    doCheck = false;

    meta = {
      description = "AI context compression CLI - reduces token usage 60-95% for LLM agents";
      homepage = "https://github.com/chopratejas/headroom";
      license = lib.licenses.asl20;
      platforms = [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ];
      mainProgram = "headroom";
    };
  };

  # toPythonApplication, not python3.withPackages: a withPackages env's bin/python
  # collides in home.packages with other python envs (school specialisation).
  headroom = pkgs.python3.pkgs.toPythonApplication headroom-pkg;

  proxyPort = 8787;
  proxyAddr = "127.0.0.1:${toString proxyPort}";

  statusHint =
    if pkgs.stdenv.hostPlatform.isDarwin
    then "launchctl list com.headroom.proxy"
    else "systemctl --user status headroom-proxy";

  # Routes one `claude` invocation through the proxy; fails clearly when it is down.
  # 127.0.0.1 rather than localhost so the client never tries ::1 first.
  headroom-claude = pkgs.writeShellScriptBin "headroom-claude" ''
    if ! (exec 3<>/dev/tcp/127.0.0.1/${toString proxyPort}) 2>/dev/null; then
      echo "headroom-claude: proxy is not running on ${proxyAddr} (${statusHint})" >&2
      exit 1
    fi
    ANTHROPIC_BASE_URL="http://${proxyAddr}" ENABLE_TOOL_SEARCH=true exec claude "$@"
  '';

  shellAliases = {
    headroom-wrap = "headroom wrap claude"; # Run claude through headroom
  };
in
delib.module {
  name = "programs.headroom";
  myconfig.ifEnabled.programs.nix-alias-browser.descriptionSources = [ ./headroom.nix ];

  options = delib.singleEnableOption false;

  home.ifEnabled = { myconfig, ... }: {
    home.packages = [ pkgs.ast-grep headroom headroom-claude ];

    programs = {
      fish.shellAbbrs = lib.mkIf (myconfig.constants.shell == "fish") shellAliases;
      zsh.shellAliases = lib.mkIf (myconfig.constants.shell == "zsh") shellAliases;
      bash.shellAliases = lib.mkIf (myconfig.constants.shell == "bash") shellAliases;
    };

    systemd.user.services.headroom-proxy = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      Unit.Description = "Headroom AI context compression proxy";
      Service = {
        ExecStart = "${headroom}/bin/headroom proxy --port ${toString proxyPort}";
        Restart = "on-failure";
        RestartSec = "5s";
      };
      Install = {
        WantedBy = [ "default.target" ];
      };
    };

    launchd.agents.headroom-proxy = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
      enable = true;
      config = {
        Label = "com.headroom.proxy";
        ProgramArguments = [ "${headroom}/bin/headroom" "proxy" "--port" (toString proxyPort) ];
        RunAtLoad = true;
        KeepAlive = true;
      };
    };
  };
}
