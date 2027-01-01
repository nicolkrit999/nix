let
  flakeRoot = let r = builtins.getEnv "FLAKE_ROOT"; in if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  lib = flake.inputs.nixpkgs.lib;
  fx = import ../../lib/fixture-host.nix flake;

  host = fx.mkNixos [{ myconfig.krit.programs.yazi.enable = lib.mkForce true; }];
  hm = fx.hmOf host;
  yazi = hm.programs.yazi;
  noCtx = builtins.unsafeDiscardStringContext;
  openerRuns = name: map (o: noCtx o.run) (yazi.settings.opener.${name} or [ ]);
  escKeys = lib.filter (e: lib.toList (e.on or [ ]) == [ "<Esc>" ]) yazi.keymap.mgr.prepend_keymap;
  copyRun = (lib.head yazi.settings.opener.copy).run;
in
{
  copy = openerRuns "copy";
  paste = openerRuns "paste";
  copyLinuxOrphan = map (o: [ (o.for or "") (o.orphan or false) ]) yazi.settings.opener.copy;
  rulesUseCopyPaste = lib.any (r: let u = lib.toList r.use; in lib.elem "copy" u && lib.elem "paste" u) yazi.settings.open.rules;
  esc = map (e: lib.toList e.run) escKeys;
  init = noCtx hm.xdg.configFile."yazi/init.lua".text;
  copyDrv = lib.head (builtins.attrNames (builtins.getContext copyRun));
  motionsDrv = yazi.plugins.relative-motions.package.drvPath;
  upstreamMotionsDrv = host.pkgs.yaziPlugins.relative-motions.drvPath;
  escapeDrv = yazi.plugins.smart-escape.package.drvPath;
  yaziSrcDrv = host.pkgs.yazi-unwrapped.srcs.code_src.drvPath;
}
