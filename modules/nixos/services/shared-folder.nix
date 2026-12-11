{ delib, lib, pkgs, config, ... }:
delib.module {
  name = "services.shared-folder";

  options = with delib; moduleOptions {
    enable = boolOption false;
    users = listOfOption str [ ];
  };

  nixos.ifEnabled =
    { cfg, myconfig, ... }:
    let
      dir = "/srv/shared";
      group = "shared";
      linkName = "Shared";

      watcher = "${pkgs.python3}/bin/python3 -I ${./shared-folder-watch.py} ${dir} ${group}";
    in
    {
      users.groups.${group} = { };

      users.users = lib.genAttrs cfg.users (_: { extraGroups = [ group ]; });

      environment.systemPackages = [ pkgs.acl ];

      systemd.tmpfiles.rules = [
        "d ${dir} 2770 root ${group} -"
        "a+ ${dir} - - - - u::rwx,g::rwx,o::---,m::rwx,g:${group}:rwx,d:u::rwx,d:g::rwx,d:o::---,d:m::rwx,d:g:${group}:rwx"
      ] ++ map
        (name: "L ${config.users.users.${name}.home}/${linkName} - - - - ${dir}")
        cfg.users;

      # The default ACL mask follows the creator's mode, so a 0644 file would stay read-only for the group; this root service (one inotify process, see shared-folder-watch.py) restores group rwX on anything created or changed, whoever authored it.
      systemd.services.shared-folder-permissions = {
        description = "Keep ${dir} group-writable for ${group}";
        wantedBy = [ "multi-user.target" ];
        after = [ "systemd-tmpfiles-setup.service" ];
        unitConfig.RequiresMountsFor = dir;
        serviceConfig = {
          ExecStart = watcher;
          Restart = "always";
          RestartSec = 2;
          ProtectSystem = "strict";
          ReadWritePaths = [ dir ];
          ProtectHome = true;
          PrivateTmp = true;
          NoNewPrivileges = true;
          CapabilityBoundingSet = [ "CAP_CHOWN" "CAP_FOWNER" "CAP_DAC_OVERRIDE" "CAP_DAC_READ_SEARCH" ];
        };
      };

      environment.persistence."/persist".directories =
        lib.mkIf myconfig.services.impermanence.enable [
          { directory = dir; user = "root"; inherit group; mode = "2770"; }
        ];
    };
}
