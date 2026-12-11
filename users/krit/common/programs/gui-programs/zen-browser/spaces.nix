{ delib, lib, ... }:
# ⚠ CLOSE ZEN BEFORE REBUILD when modifying this file.
delib.module {
  name = "krit.programs.zen-browser";

  home.ifEnabled = { cfg, ... }: {
    programs.zen-browser.profiles.default = {
      # ── Containers (cookie isolation, like separate browser profiles) ───────
      # Icons must be predefined Firefox strings, not emoji.
      containersForce = true;
      containers = lib.filterAttrs (name: _: !cfg.universityOnly || name == "University") {
        "General" = {
          id = 1;
          color = "green";
          icon = "circle";
        };
        "Secondary" = {
          id = 2;
          color = "purple";
          icon = "fingerprint";
        };
        "Work" = {
          id = 3;
          color = "blue";
          icon = "briefcase";
        };
        "University" = {
          id = 4;
          color = "turquoise";
          icon = "tree";
        };
      };

      spacesForce = true;
      spaces = lib.filterAttrs (name: _: !cfg.universityOnly || name == "University") {
        "General" = {
          position = 1000;
          icon = "🏠️";
          container = 1;
        };
        "Secondary" = {
          position = 2000;
          icon = "❔";
          container = 2;
        };
        "Work" = {
          position = 3000;
          icon = "💼";
          container = 3;
        };
        "University" = {
          position = 4000;
          icon = "📚️";
          container = 4;
        };
      };
    };
  };
}
