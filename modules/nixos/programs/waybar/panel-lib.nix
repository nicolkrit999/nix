# Plain functions for the bar's panels, shared by the waybar modules and swaync.nix.
{ pkgs }:
{
  # One panel of the bar at a time, for the bar modules and the keyboard shortcuts alike.
  opener = pkgs.writeShellApplication {
    name = "waybar-panel";
    runtimeInputs = [ pkgs.coreutils pkgs.procps pkgs.systemd pkgs.util-linux ];
    text = builtins.readFile ./panel.sh;
  };

  # Its click catchers on the other monitors cover their bars, so a bar click there only closed it.
  swaync = pkgs.swaynotificationcenter.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace src/blankWindow/blankWindow.vala \
        --replace-fail 'set_exclusive_zone (this, -1)' 'set_exclusive_zone (this, 0)'
    '';
  });
}
