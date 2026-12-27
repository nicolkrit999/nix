{ delib, lib, ... }:
delib.module {
  name = "programs.shell-env";

  options = with delib; moduleOptions {
    javaHome = boolOption false;
  };

  home.always =
    { myconfig, ... }:
    let
      cfg = myconfig.programs.shell-env;
      currentShell = myconfig.constants.shell;
      posixJavaHome = ''
        if command -v java >/dev/null 2>&1; then
          export JAVA_HOME="$(dirname "$(dirname "$(readlink -f "$(command -v java)")")")"
        fi
      '';
    in
    lib.mkIf cfg.javaHome {
      programs.bash.initExtra = lib.mkIf (currentShell == "bash") posixJavaHome;
      programs.zsh.initContent = lib.mkIf (currentShell == "zsh") posixJavaHome;
      programs.fish.interactiveShellInit = lib.mkIf (currentShell == "fish") ''
        if command -v java >/dev/null 2>&1
          set -gx JAVA_HOME (path dirname (path dirname (path resolve (command -v java))))
        end
      '';
    };
}
