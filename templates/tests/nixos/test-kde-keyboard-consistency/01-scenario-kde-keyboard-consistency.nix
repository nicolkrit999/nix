let
  flakeRoot =
    let
      r = builtins.getEnv "FLAKE_ROOT";
    in
    if r != "" then r else "/home/krit/nix";
  flake = builtins.getFlake "path:${flakeRoot}";
  lib = flake.inputs.nixpkgs.lib;

  hmOf = c: c.home-manager.users.${c.myconfig.constants.user};
  kdeOn = c: c.myconfig.programs.kde.enable;

  kxkbValue =
    c: key:
    let
      layout = (hmOf c).programs.plasma.configFile.kxkbrc.Layout or { };
    in
      layout.${key}.value or null;

  same =
    what: got: want:
    if got == want then
      "ok"
    else
      "FAIL: kxkbrc ${what} is ${if got == null then "unset" else "\"${got}\""}, expected \"${want}\"";

  sameOrUnset = what: got: want: if got == null then "ok" else same what got want;

  checksOf =
    c:
    let
      k = c.myconfig.constants;
    in
    {
      "kxkbrc LayoutList == constants.keyboardLayout" = same "LayoutList" (kxkbValue c "LayoutList") k.keyboardLayout;
      "kxkbrc VariantList == constants.keyboardVariant" = same "VariantList" (kxkbValue c "VariantList") k.keyboardVariant;
      "kxkbrc Options unset or == constants.keyboardOptions" = sameOrUnset "Options" (kxkbValue c "Options") k.keyboardOptions;
      "kxkbrc LayoutList == services.xserver.xkb.layout" = same "LayoutList" (kxkbValue c "LayoutList") c.services.xserver.xkb.layout;
      "kxkbrc VariantList == services.xserver.xkb.variant" = same "VariantList" (kxkbValue c "VariantList") c.services.xserver.xkb.variant;
    };

  fx = import ../../lib/fixture-host.nix flake;
  force = lib.mkForce;
  kdeFixture = constants: (fx.mkNixos [{
    myconfig.programs.kde.enable = force true;
    myconfig.constants = lib.mapAttrs (_: force) constants;
  }]).config;

  fixtureFollows =
    label: constants: key: want:
    let
      c = kdeFixture constants;
    in
    {
      inherit label;
      result =
        if !(kdeOn c) then "FAIL: fixture lost KDE, control is vacuous" else same key (kxkbValue c key) want;
    };

  fixtureBase = kdeFixture { };
  fixtureBaseChecks = lib.mapAttrsToList
    (k: v: { label = "fixture (module defaults): ${k}"; result = if kdeOn fixtureBase then v else "FAIL: fixture lost KDE, check is vacuous"; })
    (checksOf fixtureBase);

  controls = [
    (fixtureFollows "control: LayoutList follows constants.keyboardLayout"
      {
        keyboardLayout = "us,de";
        keyboardVariant = ",";
      } "LayoutList" "us,de")
    (fixtureFollows "control: VariantList follows constants.keyboardVariant"
      {
        keyboardLayout = "us,de";
        keyboardVariant = "intl,";
      } "VariantList" "intl,")
    {
      label = "control: comparator rejects a mismatch";
      result = if same "Options" "grp:alt_shift_toggle" "grp:ctrl_alt_toggle" == "ok" then "FAIL: mismatch accepted" else "ok";
    }
    {
      label = "control: unset-tolerant comparator still rejects a mismatch";
      result = if sameOrUnset "Options" "grp:alt_shift_toggle" "grp:ctrl_alt_toggle" == "ok" then "FAIL: mismatch accepted" else "ok";
    }
    {
      label = "control: unset-tolerant comparator accepts an unset value";
      result = if sameOrUnset "Options" null "grp:ctrl_alt_toggle" == "ok" then "ok" else "FAIL: unset rejected";
    }
    {
      label = "control: comparator rejects an unset value";
      result = if same "Options" null "grp:ctrl_alt_toggle" == "ok" then "FAIL: unset accepted" else "ok";
    }
  ];

  multi = kdeFixture {
    keyboardLayout = "us,it,de,fr";
    keyboardVariant = "alt-intl,,,";
    keyboardOptions = "grp:ctrl_alt_toggle";
  };
  multiChecks =
    lib.mapAttrsToList
      (k: v: { label = "fixture (multi-layout): ${k}"; result = if kdeOn multi then v else "FAIL: fixture lost KDE, check is vacuous"; })
      (checksOf multi)
    ++ [
      {
        label = "fixture (multi-layout): kxkbrc Options is set";
        result = same "Options" (kxkbValue multi "Options") "grp:ctrl_alt_toggle";
      }
    ];

  render = rs: lib.concatMapStrings (r: "${r.label}\t${r.result}\n") rs;
in
{
  report = render multiChecks;
  control = render (fixtureBaseChecks ++ controls);
}
