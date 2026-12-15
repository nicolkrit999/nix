# Set default applications; without it the system cannot open files/directories/links
{ delib
, lib
, pkgs
, config
, ...
}:
let
  mediaRoles = {
    videoPlayer = {
      default = "mpv";
      types = [
        "video/mp4"
        "video/x-m4v"
        "video/quicktime"
        "video/x-matroska"
        "video/webm"
        "video/vnd.avi"
        "video/x-msvideo"
        "video/mp2t"
        "video/mpeg"
        "video/3gpp"
        "video/ogg"
        "video/x-flv"
        "application/mxf"
      ];
    };
    audioPlayer = {
      default = "mpv";
      types = [
        "audio/mpeg"
        "audio/mp3"
        "audio/x-mp3"
        "audio/mp4"
        "audio/x-m4a"
        "audio/aac"
        "audio/flac"
        "audio/x-flac"
        "audio/ogg"
        "audio/vorbis"
        "audio/x-vorbis+ogg"
        "audio/opus"
        "audio/x-opus+ogg"
        "audio/wav"
        "audio/x-wav"
        "audio/webm"
        "audio/x-matroska"
        "audio/x-ms-wma"
        "audio/aiff"
        "audio/x-aiff"
        "audio/x-ape"
        "audio/x-wavpack"
        "audio/x-mpegurl"
        "audio/x-scpls"
        "application/ogg"
      ];
    };
    imageViewer = {
      default = "gwenview";
      types = [
        "image/jpeg"
        "image/png"
        "image/gif"
        "image/webp"
        "image/avif"
        "image/bmp"
        "image/tiff"
        "image/x-icon"
        "image/vnd.microsoft.icon"
        "image/svg+xml"
        "image/heif"
        "image/heic"
        "image/jxl"
        "image/vnd.adobe.photoshop"
        "image/x-xcf"
        "image/x-dcraw"
        "image/x-adobe-dng"
        "image/x-canon-cr2"
        "image/x-canon-cr3"
        "image/x-nikon-nef"
        "image/x-sony-arw"
        "image/x-fuji-raf"
        "image/x-olympus-orf"
        "image/x-panasonic-rw2"
        "image/x-pentax-pef"
      ];
    };
    pdfViewer = {
      default = "zathura";
      types = [ "application/pdf" ];
    };
    docEditor = {
      default = "libreoffice";
      types = [
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        "application/vnd.openxmlformats-officedocument.wordprocessingml.template"
        "application/vnd.oasis.opendocument.text"
        "application/vnd.oasis.opendocument.text-template"
        "application/msword"
        "application/rtf"
        "text/rtf"
      ];
    };
    sheetEditor = {
      default = "libreoffice";
      types = [
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        "application/vnd.openxmlformats-officedocument.spreadsheetml.template"
        "application/vnd.oasis.opendocument.spreadsheet"
        "application/vnd.oasis.opendocument.spreadsheet-template"
        "application/vnd.ms-excel"
        "text/csv"
      ];
    };
    slideEditor = {
      default = "libreoffice";
      types = [
        "application/vnd.openxmlformats-officedocument.presentationml.presentation"
        "application/vnd.openxmlformats-officedocument.presentationml.slideshow"
        "application/vnd.oasis.opendocument.presentation"
        "application/vnd.oasis.opendocument.presentation-template"
        "application/vnd.ms-powerpoint"
      ];
    };
    archiveManager = {
      default = "ark";
      types = [
        "application/zip"
        "application/x-tar"
        "application/gzip"
        "application/x-compressed-tar"
        "application/x-bzip2"
        "application/x-bzip2-compressed-tar"
        "application/x-xz"
        "application/x-xz-compressed-tar"
        "application/zstd"
        "application/x-zstd-compressed-tar"
        "application/x-lzma"
        "application/x-7z-compressed"
        "application/vnd.rar"
        "application/x-rar"
      ];
    };
  };

  desktopIds = {
    mpv = "mpv.desktop";
    vlc = "vlc.desktop";
    celluloid = "io.github.celluloid_player.Celluloid.desktop";
    haruna = "org.kde.haruna.desktop";
    gwenview = "org.kde.gwenview.desktop";
    okular = "org.kde.okular.desktop";
    zathura = "org.pwmt.zathura.desktop";
    ark = "org.kde.ark.desktop";
    file-roller = "org.gnome.FileRoller.desktop";
    kate = "org.kde.kate.desktop";
    thunderbird = "thunderbird.desktop";
    kmail = "org.kde.kmail2.desktop";
    evolution = "org.gnome.Evolution.desktop";
  };

  officeDesktopIds = {
    docEditor = "writer.desktop";
    sheetEditor = "calc.desktop";
    slideEditor = "impress.desktop";
  };

  kdeFirst = [ "ark" "gwenview" "okular" "haruna" ];

  isFlatpakId = name: builtins.match "[A-Za-z0-9_-]+(\\.[A-Za-z0-9_-]+){2,}" name != null;

  isDesktopId = lib.hasSuffix ".desktop";

  desktopIdOf =
    role: name:
    if isDesktopId name then
      name
    else if isFlatpakId name then
      "${name}.desktop"
    else if lib.hasPrefix "libreoffice" name && officeDesktopIds ? ${role} then
      officeDesktopIds.${role}
    else
      desktopIds.${name} or "${name}.desktop";

  getPkg =
    name:
    if builtins.elem name kdeFirst && pkgs.kdePackages ? ${name} then
      pkgs.kdePackages.${name}
    else
      pkgs.${name} or pkgs.kdePackages.${name} or null;

  providedBy =
    myconfig:
    let
      user = myconfig.constants.user;

      # removed options throw when read; treat as disabled
      readEnable =
        path:
        let
          r = builtins.tryEval (lib.attrByPath path false config);
        in
        r.success && r.value == true;
    in
    rec {
      isProgramEnabled =
        name:
        readEnable [ "programs" name "enable" ]
        || readEnable [ "home-manager" "users" user "programs" name "enable" ];

      userPackageNames = map lib.getName (
        lib.attrByPath [ "home-manager" "users" user "home" "packages" ] [ ] config
      );

      flatpakIds = map (p: if builtins.isAttrs p then p.appId else p) (
        lib.attrByPath [ "services" "flatpak" "packages" ] [ ] config
        ++ lib.attrByPath [ "home-manager" "users" user "services" "flatpak" "packages" ] [ ] config
      );

      appimageNames = map (a: a.pname) (lib.attrByPath [ "myconfig" "programs" "appimages" "apps" ] [ ] config);

      isProvided = name: isProgramEnabled name || builtins.elem name userPackageNames;
    };

  resolveExtras =
    myconfig:
    let
      p = providedBy myconfig;
      entries = map
        (name: {
          inherit name;
          pkg = getPkg name;
          ok = getPkg name != null || p.isProvided name;
        })
        (lib.unique myconfig.mime.extraAppPackages);
    in
    {
      install = lib.concatMap
        (e: lib.optional (e.pkg != null && !p.isProvided e.name) e.pkg)
        entries;
      okNames = map (e: e.name) (lib.filter (e: e.ok) entries);
      unresolved = map (e: e.name) (lib.filter (e: !e.ok) entries);
    };

  desktopIdProvidedBy =
    names: id:
    let
      stem = lib.removeSuffix ".desktop" id;
      lastSegment = lib.toLower (lib.last (lib.splitString "." stem));
    in
    lib.any
      (n:
      desktopIds.${n} or "${n}.desktop" == id
      || lastSegment == lib.replaceStrings [ "-" "_" ] [ "" "" ] (lib.toLower n))
      names;

  resolveMedia =
    myconfig:
    let
      p = providedBy myconfig;
      extras = resolveExtras myconfig;

      desktopIdProvidedByExtra = desktopIdProvidedBy extras.okNames;

      isPresent =
        name:
        if isDesktopId name then
          let
            stem = lib.removeSuffix ".desktop" name;
          in
          (isFlatpakId stem && builtins.elem stem p.flatpakIds) || desktopIdProvidedByExtra name
        else if isFlatpakId name then
          builtins.elem name p.flatpakIds
        else
          getPkg name != null || p.isProgramEnabled name || builtins.elem name p.userPackageNames;
    in
    lib.mapAttrs
      (
        role: spec:
        let
          want = myconfig.mime.${role};
          usable = want == spec.default || isPresent want;
          name = if usable then want else spec.default;
          external = isFlatpakId name || isDesktopId name;
        in
        {
          inherit role want name;
          inherit (spec) types;
          fellBack = !usable;
          flatpak = isFlatpakId name;
          desktop = desktopIdOf role name;
          install = lib.optional
            (!external && getPkg name != null && !p.isProgramEnabled name && !builtins.elem name p.userPackageNames)
            (getPkg name);
        }
      )
      mediaRoles;

  # Optional mail client (flatpak app id, programs.appimages pname, package name, or the .desktop id of one) for mailto: links and
  # .eml files; "" keeps the thunderbird/browser fallback. Not in mediaRoles: those always fall back to an installable default package.
  resolveMailClient =
    myconfig:
    let
      want = myconfig.mime.mailClient;
      stem = lib.removeSuffix ".desktop" want;
      p = providedBy myconfig;
      extras = resolveExtras myconfig;
      isDesk = isDesktopId want;

      externalPresent =
        (isFlatpakId stem && builtins.elem stem p.flatpakIds)
        || builtins.elem stem p.appimageNames;

      candidates =
        if isDesk then
          lib.filter (n: !isFlatpakId n) (lib.attrNames (lib.filterAttrs (_: v: v == want) desktopIds) ++ [ stem ])
        else
          [ want ];

      pkgPresent =
        want != "" && !isFlatpakId stem && (
          if isDesk then
            lib.any p.isProvided candidates || desktopIdProvidedBy extras.okNames want
          else
            getPkg want != null || p.isProvided want
        );

      present = externalPresent || pkgPresent;
    in
    {
      inherit want;
      desktop =
        if want == "" || !present then null
        else if externalPresent then "${stem}.desktop"
        else if isDesk then want
        else desktopIdOf "mailClient" want;
      install = lib.optional
        (want != "" && !externalPresent && !isDesk && !isFlatpakId want && getPkg want != null && !p.isProvided want)
        (getPkg want);
      # No flatpaks at all (e.g. a specialisation without them): silent fallback; a typo on a host with flatpaks still warns
      fellBack = want != "" && !present && p.flatpakIds != [ ];
    };
in
delib.module {
  name = "mime";
  options = with delib; moduleOptions {
    enable = boolOption true;

    # Default apps per file family: a package name, a flatpak app id, or a desktop id.
    # A value ending in .desktop (e.g. "org.kde.kate.desktop") is used verbatim as the desktop id; it counts as present
    # when its package is listed in extraAppPackages (and resolves) or its flatpak id is in services.flatpak.packages,
    # otherwise the role falls back to its default with a warning.
    videoPlayer = strOption "mpv"; # mp4 mkv webm avi mov
    audioPlayer = strOption "mpv"; # mp3 flac ogg wav m4a
    imageViewer = strOption "gwenview"; # jpg png gif webp avif svg
    pdfViewer = strOption "zathura"; # pdf
    docEditor = strOption "libreoffice"; # docx doc odt rtf
    sheetEditor = strOption "libreoffice"; # xlsx xls ods csv
    slideEditor = strOption "libreoffice"; # pptx ppt odp
    archiveManager = strOption "ark"; # zip tar gz 7z rar
    mailClient = strOption ""; # mailto: links, .eml; flatpak id (in services.flatpak.packages), programs.appimages pname or package name (pkgs/pkgs.kdePackages, installed if not otherwise provided), "" = thunderbird when enabled, else the browser

    # Package names (pkgs, then pkgs.kdePackages) installed once into systemPackages for role overrides whose package
    # is not otherwise installed, e.g. docEditor = "org.kde.kate.desktop"; extraAppPackages = [ "kate" ]
    extraAppPackages = listOfOption str [ ];

    # Editor name (constants.editor) -> desktop id that replaces the generated terminal-editor entry
    editorDesktopIds = attrsOfOption str { };
  };

  nixos.ifEnabled =
    { myconfig, ... }:
    let
      media = lib.attrValues (resolveMedia myconfig);
      extras = resolveExtras myconfig;
    in
    {
      home-manager.users.${myconfig.constants.user}.xdg.configFile."mimeapps.list".force = true;

      environment.systemPackages = lib.unique (lib.concatMap (e: e.install) media ++ extras.install ++ (resolveMailClient myconfig).install);

      warnings =
        lib.concatMap
          (e:
            lib.optional e.fellBack
              "mime: ${e.role} = \"${e.want}\" is ${
                if isDesktopId e.want then "neither provided by mime.extraAppPackages nor a flatpak id in services.flatpak.packages"
                else if isFlatpakId e.want then "not in services.flatpak.packages"
                else "neither a package in pkgs/pkgs.kdePackages nor provided by an enabled module"
              }; using the default \"${e.name}\" instead.")
          media
        ++ lib.optional (resolveMailClient myconfig).fellBack
          "mime: mailClient = \"${myconfig.mime.mailClient}\" is neither a flatpak id in services.flatpak.packages, a programs.appimages pname nor a package name in pkgs/pkgs.kdePackages (or provided by an enabled module); using the thunderbird/browser fallback instead."
        ++ lib.optional (extras.unresolved != [ ])
          "mime: extraAppPackages has names that are neither a package in pkgs/pkgs.kdePackages nor provided by an enabled module (${lib.concatStringsSep ", " extras.unresolved}); nothing is installed for them.";
    };

  home.ifEnabled =
    { myconfig
    , ...
    }:
    let
      mediaDefaults = lib.mergeAttrsList (
        map (e: lib.genAttrs e.types (_: e.desktop)) (lib.attrValues (resolveMedia myconfig))
      );

      editor = myconfig.constants.editor;
      browser = myconfig.constants.browser;
      termName = myconfig.constants.terminal.name;
      fileManager = myconfig.constants.fileManager;

      nvimEntry = {
        bin = "nvim";
        icon = "nvim";
        name = "Neovim (User)";
      };

      editorOverride = myconfig.mime.editorDesktopIds.${editor} or null;

      termEditors = {
        neovim = nvimEntry;
        nvim = nvimEntry;
        vim = {
          bin = "vim";
          icon = "vim";
          name = "Vim (User)";
        };
        nano = {
          bin = "nano";
          icon = "nano";
          name = "Nano (User)";
        };
        helix = {
          bin = "hx";
          icon = "helix";
          name = "Helix (User)";
        };
      };

      isTermEditor = builtins.hasAttr editor termEditors && editorOverride == null;
      editorConfig = termEditors.${editor};

      browserDesktopMap = {
        "chrome" = "google-chrome.desktop";
        "chromium" = "chromium-browser.desktop";
      };

      myEditor =
        if editorOverride != null then
          editorOverride
        else if isTermEditor then
          "user-${editor}.desktop"
        else if editor == "vscode" || editor == "code" then
          "code.desktop"
        else
          "${editor}.desktop";

      myBrowser = browserDesktopMap.${browser} or "${browser}.desktop";

      mailClient = (resolveMailClient myconfig).desktop;

      myMailer =
        if mailClient != null then
          mailClient
        else if (myconfig.programs.thunderbird.enable or false) then
          "thunderbird.desktop"
        else
          myBrowser;

      myFileManager =
        if fileManager == "dolphin" then "org.kde.dolphin.desktop" else "${fileManager}.desktop";

    in
    {
      # -----------------------------------------------------------------------
      # 🖥️ CUSTOM DESKTOP ENTRY (Terminal Editors Only)
      # -----------------------------------------------------------------------
      xdg.desktopEntries = lib.mkIf isTermEditor {
        "user-${editor}" = {
          inherit (editorConfig) name icon;
          genericName = "Text Editor";
          comment = "Edit text files in ${termName}";
          exec = "${termName} -e ${editorConfig.bin} %F";
          terminal = false;
          categories = [
            "Utility"
            "TextEditor"
          ];
          mimeType = [
            "text/plain"
            "text/markdown"
            "text/x-nix"
          ];
        };
      };

      # -----------------------------------------------------------------------
      # 📂 MIME ASSOCIATIONS
      # -----------------------------------------------------------------------
      xdg.mimeApps = {
        enable = true;
        defaultApplications = {
          # Directories
          "inode/directory" = myFileManager;

          # Browser
          "text/html" = myBrowser;
          "x-scheme-handler/http" = myBrowser;
          "x-scheme-handler/https" = myBrowser;
          "x-scheme-handler/about" = myBrowser;
          "x-scheme-handler/unknown" = myBrowser;

          # Mail (mime.mailClient, else Thunderbird when enabled, otherwise the browser)
          "x-scheme-handler/mailto" = myMailer;
        } // lib.optionalAttrs (mailClient != null) {
          "message/rfc822" = mailClient;
        } // {

          # Editor
          "text/plain" = myEditor;
          "text/markdown" = myEditor;
          "application/x-shellscript" = myEditor;
          "application/json" = myEditor;
          "text/x-nix" = myEditor;
        } // mediaDefaults;
      };
    };
}
