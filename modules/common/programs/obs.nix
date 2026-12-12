{ delib
, lib
, pkgs
, moduleSystem
, inputs
, ...
}:
let
  isDarwin = moduleSystem == "darwin";
  # Darwin keeps the homebrew cask (the plugin below is Linux-only) and its own folder names.
  # A dedicated subfolder so the borg excludes can skip only the (large) recordings, not all videos.
  recordingsDir = if isDarwin then "Movies/obs" else "Videos/obs";
  profilesDir = if isDarwin then "Library/Application Support/obs-studio" else ".config/obs-studio";
in
delib.module {
  name = "programs.obs";
  options = delib.singleEnableOption false;

  home.ifEnabled = {
    programs.obs-studio = lib.mkIf (!isDarwin) {
      enable = true;
      plugins = [
        pkgs.obs-studio-plugins.obs-pipewire-audio-capture # Application Audio Capture (PipeWire): one app's audio, no virtual sink
      ];
    };

    home.activation.obsRecordingsDir = inputs.home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run mkdir -p "$HOME/${recordingsDir}"

      # OBS keeps its settings in a mutable basic.ini it rewrites on exit. Only a path still equal to
      # $HOME (the OBS default) or to the plain ~/Videos or ~/Movies folder (an earlier version of this
      # module) is moved to the recordings folder, so a folder chosen on purpose is left alone. If OBS
      # is open while this runs it writes the old value back on exit; rerun after closing it.
      for ini in "$HOME/${profilesDir}"/basic/profiles/*/basic.ini; do
        [ -f "$ini" ] || continue
        run ${pkgs.gnused}/bin/sed -i -E \
          "s,^(FilePath|RecFilePath|FFFilePath)=$HOME(/Videos|/Movies)?/?\$,\1=$HOME/${recordingsDir}," "$ini" || true
      done
    '';
  };
}
