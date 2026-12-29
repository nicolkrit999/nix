{ delib
, pkgs
, lib
, ...
}:
delib.module {
  name = "programs.kde";
  options = delib.singleEnableOption false;

  nixos.ifEnabled = {
    services.desktopManager.plasma6.enable = true;

    # file-capability wrapper would make the binary AT_SECURE (loader strips LD_*, breaks flatpak apps); reason inferred from b1b0fffa, not confirmed
    security.wrappers.kwin_wayland.capabilities = lib.mkForce "";

    # ark, gwenview and okular are role defaults of the mime module (archiveManager, imageViewer, pdfViewer): mime installs
    # whichever app a host picks per role, so Plasma must not install them on top
    environment.plasma6.excludePackages = with pkgs.kdePackages; [
      ark
      discover
      elisa
      gwenview
      khelpcenter
      krdp # remote desktop server, not used
      konsole
      okular
      oxygen
    ];

    # plasma6 enables kde-pim via mkDefault and excludePackages cannot remove it; calendar/contacts come from gnome-calendar/gnome-contacts (local-packages-common.nix), mail from the mime.mailClient app
    programs.kde-pim.enable = false;

    # kwallet pieces cannot be excluded from plasma6: see Documentation/usage/gotchas/secret-service-single-provider.md
    systemd.user.services.plasma-kwallet-pam.enable = false;

    # kwalletd6 stays on as a thin frontend that wraps the Secret Service
    # (gnome-keyring), so KIO, plasma-nm and QtKeychain apps keep working.
    # ksecretd, the KDE Secret Service store, is off so that gnome-keyring is
    # the only org.freedesktop.secrets provider.
    environment.etc."xdg/kwalletrc".text = ''
      [Wallet]
      First Use=false
      Enabled=true
      [KSecretD]
      Enabled=false
      [org.freedesktop.secrets]
      apiEnabled=false
      [Migration]
      MigrateTo3rdParty=false
    '';

    # KWin (Plasma and the KWin SDDM greeter): flat mouse. The Touchpad group is required, without it touchpads
    # would inherit the Pointer group; 2 is libinput's adaptive profile
    environment.etc."xdg/kcminputrc".text = ''
      [Libinput][Defaults][Pointer]
      PointerAccelerationProfile=1
      [Libinput][Defaults][Touchpad]
      PointerAccelerationProfile=2
    '';
  };

  home.ifEnabled = {
    # PAM kwallet is forced off, so the PAM-driven wallet init is a no-op.
    xdg.configFile."autostart/pam_kwallet_init.desktop".text = ''
      [Desktop Entry]
      Type=Application
      Name=pam_kwallet_init
      Hidden=true
    '';
  };
}
