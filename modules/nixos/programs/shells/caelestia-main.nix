{ delib
, inputs
, pkgs
, lib
, ...
}:
let
  activeOnHyprland = cfg: parent:
    pkgs.stdenv.hostPlatform.isx86_64
    && cfg.enable
    && cfg.enableOnHyprland
    && parent.hyprland.enable;
in
delib.module {
  name = "programs.caelestia";

  options =
    with delib;
    moduleOptions {
      enable = boolOption false;
      enableOnHyprland = boolOption false;
    };

  # always: the HM `imports` must live in an always block; activation is gated per option below.
  home.always =
    { cfg
    , parent
    , myconfig
    , ...
    }:
    let
      active = activeOnHyprland cfg parent;

      # The flake input is only evaluated on x86_64; other arches get an empty stand-in.
      upstreamPkg =
        if pkgs.stdenv.hostPlatform.isx86_64
        then inputs.caelestia-shell.packages.${pkgs.stdenv.hostPlatform.system}.with-cli
        else pkgs.emptyDirectory;

      # shell.json lives in ~/dotfiles and names the fallback font, so a host font is applied by
      # hiding those families from Caelestia's own fontconfig and aliasing them to the host's.
      font = myconfig.constants.resolvedFont;
      renames = lib.filter (r: !(lib.elem r.from [ font.name font.propo font.mono ])) (
        lib.optionals font.explicit (
          map (kind: { from = font.fallback.${kind}; to = font.${kind}; }) [ "name" "propo" "mono" ]
        )
      );
      fontRule = r: ''
        <selectfont><rejectfont><pattern><patelt name="family"><string>${r.from}</string></patelt></pattern></rejectfont></selectfont>
        <match target="pattern">
          <test qual="any" name="family"><string>${r.from}</string></test>
          <edit name="family" mode="assign" binding="strong"><string>${r.to}</string></edit>
        </match>
      '';
      # Upstream's own font dirs (nix/default.nix) plus the host's, then the rules above.
      baseFontsConf = pkgs.makeFontsConf {
        fontDirectories = [ pkgs.material-symbols pkgs.rubik pkgs.nerd-fonts.caskaydia-cove ] ++ font.packages;
      };
      fontsConf = pkgs.writeText "caelestia-host-fonts.conf" ''
        <?xml version="1.0"?>
        <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
        <fontconfig>
          <include>${baseFontsConf}</include>
          ${lib.concatMapStrings fontRule renames}
        </fontconfig>
      '';
      setFontconfig = "--set FONTCONFIG_FILE \"";

      caelestiaPkg =
        if renames == [ ] || !pkgs.stdenv.hostPlatform.isx86_64
        then upstreamPkg
        else
          upstreamPkg.overrideAttrs (old: {
            # The wrapper is compiled, so the path is swapped before it is made; upstream's value
            # moves to an unused variable.
            postInstall =
              assert lib.assertMsg (lib.hasInfix setFontconfig old.postInstall)
                "caelestia-shell no longer sets FONTCONFIG_FILE as expected, see caelestia-main.nix";
              builtins.replaceStrings [ setFontconfig ]
                [ "${setFontconfig}${fontsConf}\" --set CAELESTIA_UPSTREAM_FONTCONFIG \"" ]
                old.postInstall;
          });

      caelestiaQS = pkgs.writeShellScriptBin "caelestiaqs" ''
        mkdir -p "$HOME/.config/caelestia"

        if [ -z "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
          for _ in {1..10}; do
            HYPRLAND_INSTANCE_SIGNATURE="$(${pkgs.hyprland}/bin/hyprctl instances | head -n 1 | cut -d " " -f 2 | tr -d ':')"
            if [ -n "$HYPRLAND_INSTANCE_SIGNATURE" ]; then break; fi
            if [ "$#" -eq 0 ]; then sleep 0.5; else break; fi
          done
          export HYPRLAND_INSTANCE_SIGNATURE
        fi

        : "''${XDG_RUNTIME_DIR:=/run/user/$(id -u)}"
        : "''${WAYLAND_DISPLAY:=wayland-1}"
        export XDG_RUNTIME_DIR WAYLAND_DISPLAY

        set -euo pipefail

        HM_PROFILE="/etc/profiles/per-user/${myconfig.constants.user}"

        unset QT_QPA_PLATFORMTHEME
        unset QT_STYLE_OVERRIDE

        qmlPaths=""
        for d in \
          "${caelestiaPkg}/lib/qt-6/qml" \
          "${caelestiaPkg}/lib/qt6/qml" \
          "${caelestiaPkg}/lib/qml" \
          "$HM_PROFILE/lib/qt-6/qml" \
          "$HM_PROFILE/lib/qt6/qml" \
          "$HM_PROFILE/lib/qml" \
          "$HOME/.config/quickshell"
        do
          if [ -d "$d" ];
          then
            if [ -z "$qmlPaths" ]; then qmlPaths="$d";
            else qmlPaths="$qmlPaths:$d"; fi
          fi
        done

        export QML2_IMPORT_PATH="$qmlPaths''${QML2_IMPORT_PATH:+:$QML2_IMPORT_PATH}"

        export QT_QPA_PLATFORM="wayland"
        export QT_QUICK_CONTROLS_STYLE="Basic"

        if [ "$#" -gt 0 ]; then
          exec "${caelestiaPkg}/bin/caelestia-shell" "$@"
        else
          exec "${caelestiaPkg}/bin/caelestia-shell" -d
        fi
      '';
    in
    {
      imports = [ inputs.caelestia-shell.homeManagerModules.default ];

      programs.caelestia = lib.mkIf active {
        enable = true;
        package = caelestiaPkg;
        cli.enable = true;
        systemd.enable = false;
      };

      fonts.fontconfig.enable = lib.mkIf active true;

      home.packages = lib.mkIf active ([
        caelestiaQS

        # Qt Dependencies
        pkgs.qt6.qt5compat
        pkgs.qt6.qtsvg
        pkgs.qt6.qtwayland
        pkgs.qt6.qtdeclarative

        pkgs.kdePackages.kirigami
      ] ++ font.packages ++ [
        pkgs.material-symbols
      ]);
    };

  nixos.always =
    { cfg
    , parent
    , myconfig
    , ...
    }:
    let
      active = activeOnHyprland cfg parent;
    in
    {
      programs.gpu-screen-recorder.enable = lib.mkIf active true;

      myconfig.programs.hyprland.shellExecOnce = lib.mkIf active [
        "sh -lc 'XDG_SCREENSHOTS_DIR=${myconfig.constants.screenshots} caelestiaqs'"
      ];
    };
}
