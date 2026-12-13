{ delib, lib, ... }:
# ⚠ CLOSE ZEN BEFORE REBUILD when modifying this file.
delib.module {
  name = "krit.programs.zen-browser";

  home.ifEnabled =
    { cfg, myconfig, ... }:
    let
      # Same derivation as the zen-browser HM module (hm-module/lib/stable-id.nix):
      # ids default to a hash of the attribute path, so we reference them
      # instead of setting `id` (which triggers an evaluation warning).
      stableId =
        seed:
        let
          h = builtins.hashString "sha256" seed;
          s = start: len: builtins.substring start len h;
          variant = builtins.substring (lib.mod (lib.fromHexString (s 16 1)) 4) 1 "89ab";
        in
        "${s 0 8}-${s 8 4}-4${s 13 3}-${variant}${s 17 3}-${s 20 12}";
      space = n: stableId "space:${n}";
      pin = n: stableId "pin:${n}";

      # The dashboard only exists where the headroom proxy runs.
      headroomPins = lib.optionalAttrs myconfig.programs.headroom.enable {
        "Claude headroom" = {
          url = "http://localhost:8787/dashboard";
          container = 1; # General
          workspace = space "General";
          folderParentId = pin "AI";
          position = 105;
        };
      };
    in
    {
      programs.zen-browser.profiles.default = {
        pinsForce = true;
        pins =
          lib.filterAttrs (_: pin: !cfg.universityOnly || (pin.workspace or null) == space "University")
            (
              {

                # ── Folders ─────────────────────────────────────────────────────────

                # General workspace
                "Utilities" = {
                  isGroup = true;
                  folderIcon = "🔧";
                  workspace = space "General";
                  position = 200;
                };
                "Self hosting" = {
                  isGroup = true;
                  folderIcon = "💿️";
                  workspace = space "General";
                  position = 300;
                };
                "Social & Entertainment" = {
                  isGroup = true;
                  folderIcon = "📺️";
                  workspace = space "General";
                  position = 400;
                };
                "Personal finance" = {
                  isGroup = true;
                  folderIcon = "🏦";
                  workspace = space "General";
                  position = 500;
                };
                "AI" = {
                  isGroup = true;
                  folderIcon = "🤖";
                  workspace = space "General";
                  position = 600;
                };

                # Secondary workspace
                "Family" = {
                  isGroup = true;
                  folderIcon = "👨‍👩‍👧";
                  workspace = space "Secondary";
                  position = 200;
                };

                # Work workspace
                "Pc building" = {
                  isGroup = true;
                  folderIcon = "🖥️";
                  workspace = space "Work";
                  position = 200;
                };
                "IT services" = {
                  isGroup = true;
                  folderIcon = "🛠️";
                  workspace = space "Work";
                  position = 300;
                };
                "MK Ticino" = {
                  isGroup = true;
                  folderIcon = "📅";
                  workspace = space "Work";
                  position = 400;
                };

                # University workspace
                "University resources" = {
                  isGroup = true;
                  folderIcon = "🎓";
                  workspace = space "University";
                  position = 200;
                };
                "Personal resources" = {
                  isGroup = true;
                  folderIcon = "📔";
                  workspace = space "University";
                  position = 300;
                };

                # ── Essential pins ───────────────────────────────────────────────────

                "Swisscom" = {
                  url = "https://www.swisscom.ch/";
                  container = 2; # Secondary
                  workspace = space "Secondary";
                  position = 100;
                  isEssential = true;
                };
                "iCorsi Essential" = {
                  title = "iCorsi";
                  url = "https://www.icorsi.ch/";
                  container = 4; # University
                  workspace = space "University";
                  position = 100;
                  isEssential = true;
                };
                "Portale Studenti Essential" = {
                  title = "Portale Studenti";
                  url = "https://portalestudenti.supsi.ch/";
                  container = 4; # University
                  workspace = space "University";
                  position = 101;
                  isEssential = true;
                };
                "Proton Mail" = {
                  url = "https://mail.proton.me/u/0/";
                  container = 1; # General
                  workspace = space "General";
                  position = 101;
                  isEssential = true;
                };
                "Proton Pass" = {
                  url = "https://pass.proton.me/u/0/";
                  container = 1; # General
                  workspace = space "General";
                  position = 102;
                  isEssential = true;
                };
                "Linkwarden Essential" = {
                  title = "Linkwarden";
                  url = "https://linkwarden.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  position = 103;
                  isEssential = true;
                };
                "Glance Essential" = {
                  title = "Glance";
                  url = "https://glance.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  position = 104;
                  isEssential = true;
                };
                "NAS Essential" = {
                  title = "NAS";
                  url = "https://ug.link/nicolnas";
                  container = 1; # General
                  workspace = space "General";
                  position = 105;
                  isEssential = true;
                };
                "Hevy" = {
                  url = "https://hevy.com/";
                  container = 1; # General
                  workspace = space "General";
                  position = 106;
                  isEssential = true;
                };
                "Portainer Essential" = {
                  title = "Portainer";
                  url = "https://portainer.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  position = 107;
                  isEssential = true;
                };
                "Claude" = {
                  url = "https://claude.ai/";
                  container = 1; # General
                  workspace = space "General";
                  position = 108;
                  isEssential = true;
                };
                "Reddit Essential" = {
                  title = "Reddit";
                  url = "https://www.reddit.com/";
                  container = 1; # General
                  workspace = space "General";
                  position = 109;
                  isEssential = true;
                };
                "YouTube Essential" = {
                  title = "YouTube";
                  url = "https://www.youtube.com/";
                  container = 1; # General
                  workspace = space "General";
                  position = 110;
                  isEssential = true;
                };
                "YouTube Music Essential" = {
                  title = "YouTube Music";
                  url = "https://music.youtube.com/";
                  container = 1; # General
                  workspace = space "General";
                  position = 111;
                  isEssential = true;
                };
                "GitHub Essential" = {
                  title = "GitHub";
                  url = "https://www.github.com/";
                  container = 1; # General
                  workspace = space "General";
                  position = 112;
                  isEssential = true;
                };
                "Actual Budget Essential" = {
                  title = "Actual Budget";
                  url = "https://budget.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  position = 113;
                  isEssential = true;
                };
                "UBS Essential" = {
                  title = "UBS";
                  url = "https://ebanking-ch2.ubs.com/";
                  container = 1; # General
                  workspace = space "General";
                  position = 114;
                  isEssential = true;
                };
                "Raiffeisen Essential" = {
                  title = "Raiffeisen";
                  url = "https://login.raiffeisen.ch/it/";
                  container = 1; # General
                  workspace = space "General";
                  position = 115;
                  isEssential = true;
                };
                "SBB Essential" = {
                  title = "SBB";
                  url = "https://www.sbb.ch/en/";
                  container = 1; # General
                  workspace = space "General";
                  position = 116;
                  isEssential = true;
                };

                # ── Utilities ─────────────────────────────────────────────────────

                "Unifi Cloud" = {
                  url = "https://unifi.ui.com/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Utilities";
                  position = 101;
                };
                "Tailscale Admin" = {
                  url = "https://console.tailscale.com/admin/machines";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Utilities";
                  position = 102;
                };
                "DownGit" = {
                  url = "https://downgit.github.io";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Utilities";
                  position = 103;
                };
                "Git Rawify" = {
                  url = "https://git-rawify.vercel.app/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Utilities";
                  position = 104;
                };
                "Cloudflare - dashboard" = {
                  url = "https://dash.cloudflare.com/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Utilities";
                  position = 105;
                };

                # ── Self hosting ──────────────────────────────────────────────────

                "Glance" = {
                  url = "https://glance.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 101;
                };
                "NAS" = {
                  url = "https://ug.link/nicolnas";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 102;
                };
                "Linkwarden" = {
                  url = "https://linkwarden.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 103;
                };
                "Budget" = {
                  url = "https://budget.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 104;
                };
                "Promemoria" = {
                  url = "https://promemoria.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 105;
                };
                "Stirling PDF" = {
                  url = "https://stirling-pdf.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 106;
                };
                "Gokapi" = {
                  url = "https://gokapi.nicolkrit.ch/login";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 107;
                };
                "PrivateBin" = {
                  url = "https://privatebin.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 108;
                };
                "Gitea" = {
                  url = "https://gitea.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 109;
                };
                "Jellyfin" = {
                  url = "https://jellyfin.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 110;
                };
                "Foto" = {
                  url = "https://foto.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 111;
                };
                "PaperlessNGX" = {
                  url = "https://paperlessngx.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 112;
                };
                "OmniTools" = {
                  url = "https://omnitools.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 113;
                };
                "IT Tools" = {
                  url = "https://it-tools.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 114;
                };
                "ByteStash" = {
                  url = "https://bytestash.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 115;
                };
                "Portainer" = {
                  url = "https://portainer.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 116;
                };
                "Uptime Kuma" = {
                  url = "https://uptime-kuma.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 117;
                };
                "Beszel" = {
                  url = "https://beszel.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 118;
                };
                "Tugtainer" = {
                  url = "https://tugtainer.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 119;
                };
                "Duplicati" = {
                  url = "https://duplicati.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 120;
                };
                "Adguard" = {
                  url = "https://adguard.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 121;
                };
                "Traefik" = {
                  url = "https://traefik.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 122;
                };
                "Pocket ID" = {
                  url = "https://pocket-id.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 123;
                };
                "Grafana" = {
                  url = "https://grafana.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 124;
                };
                "qBittorrent" = {
                  url = "https://qbit-torrent.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 125;
                };
                "Home Assistant" = {
                  url = "https://home-assistant.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 126;
                };
                "Fitness" = {
                  url = "https://sparkyfitness.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Self hosting";
                  position = 127;
                };

                # ── Social & Entertainment ────────────────────────────────────────

                "YouTube" = {
                  url = "https://www.youtube.com/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Social & Entertainment";
                  position = 101;
                };
                "YouTube Music" = {
                  url = "https://music.youtube.com/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Social & Entertainment";
                  position = 102;
                };
                "Twitch" = {
                  url = "https://www.twitch.tv/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Social & Entertainment";
                  position = 103;
                };
                "Reddit" = {
                  url = "https://www.reddit.com/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Social & Entertainment";
                  position = 104;
                };

                # ── Personal finance ──────────────────────────────────────────────

                "Actual Budget" = {
                  url = "https://budget.nicolkrit.ch/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Personal finance";
                  position = 101;
                };
                "Raiffeisen" = {
                  url = "https://login.raiffeisen.ch/it";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Personal finance";
                  position = 102;
                };
                "UBS" = {
                  url = "https://ebanking-ch2.ubs.com/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "Personal finance";
                  position = 103;
                };

                # ── AI ────────────────────────────────────────────────────────────

                "Claude AI" = {
                  url = "https://claude.ai/new";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 101;
                };
                "Claude Console" = {
                  url = "https://platform.claude.com/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 102;
                };
                "Claude agent floor" = {
                  url = "http://localhost:4317/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 103;
                };
                "Claude mem" = {
                  url = "http://localhost:37700/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 104;
                };
                "Claude context 7" = {
                  url = "http://localhost:4747/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 106;
                };
                "Copilot" = {
                  url = "https://github.com/copilot";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 107;
                };
                "ChatGPT" = {
                  url = "https://chatgpt.com/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 108;
                };
                "Gemini" = {
                  url = "https://gemini.google.com/app";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 109;
                };
                "Grok" = {
                  url = "https://grok.com/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 110;
                };
                "Perplexity" = {
                  url = "https://www.perplexity.ai";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 111;
                };
                "Mistral" = {
                  url = "https://chat.mistral.ai/chat";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 112;
                };
                "Deepseek" = {
                  url = "https://www.deepseek.com/en/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 113;
                };
                "GLM" = {
                  url = "https://chat.z.ai/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 114;
                };
                "Kimi" = {
                  url = "https://www.kimi.com/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 115;
                };
                "Openrouter" = {
                  url = "https://openrouter.ai/";
                  container = 1; # General
                  workspace = space "General";
                  folderParentId = pin "AI";
                  position = 116;
                };

                # ── Family ────────────────────────────────────────────────────────

                "Bluewin Mail" = {
                  url = "https://email.bluewin.ch/appsuite/";
                  container = 2; # Secondary
                  workspace = space "Secondary";
                  folderParentId = pin "Family";
                  position = 101;
                };
                "Casa" = {
                  url = "https://casa.nicolkrit.ch/";
                  container = 2; # Secondary
                  workspace = space "Secondary";
                  folderParentId = pin "Family";
                  position = 102;
                };
                "Foto Root Family" = {
                  title = "Foto";
                  url = "https://foto.nicolkrit.ch/";
                  container = 2; # Secondary
                  workspace = space "Secondary";
                  folderParentId = pin "Family";
                  position = 103;
                };
                "Jellyfin Family" = {
                  title = "Jellyfin";
                  url = "https://jellyfin.nicolkrit.ch/";
                  container = 2; # Secondary
                  workspace = space "Secondary";
                  folderParentId = pin "Family";
                  position = 104;
                };
                "Gokapi Family" = {
                  title = "Gokapi";
                  url = "https://gokapi.nicolkrit.ch/login";
                  container = 2; # Secondary
                  workspace = space "Secondary";
                  folderParentId = pin "Family";
                  position = 105;
                };
                "Mealie" = {
                  url = "https://ricette.nicolkrit.ch/";
                  container = 2; # Secondary
                  workspace = space "Secondary";
                  folderParentId = pin "Family";
                  position = 106;
                };
                "Grocy" = {
                  url = "https://grocy.nicolkrit.ch/";
                  container = 2; # Secondary
                  workspace = space "Secondary";
                  folderParentId = pin "Family";
                  position = 107;
                };
                "Navidrome" = {
                  url = "https://navidrome.nicolkrit.ch/";
                  container = 2; # Secondary
                  workspace = space "Secondary";
                  folderParentId = pin "Family";
                  position = 108;
                };
                "Kavita" = {
                  url = "https://kavita.nicolkrit.ch/";
                  container = 2; # Secondary
                  workspace = space "Secondary";
                  folderParentId = pin "Family";
                  position = 109;
                };
                "Surmai" = {
                  url = "https://viaggi.nicolkrit.ch/";
                  container = 2; # Secondary
                  workspace = space "Secondary";
                  folderParentId = pin "Family";
                  position = 110;
                };
                "Budget Family" = {
                  title = "Budget";
                  url = "https://budget.nicolkrit.ch/";
                  container = 2; # Secondary
                  workspace = space "Secondary";
                  folderParentId = pin "Family";
                  position = 111;
                };

                # ── Pc building ───────────────────────────────────────────────────

                "PCPartPicker" = {
                  url = "https://pcpartpicker.com/";
                  container = 3; # Work
                  workspace = space "Work";
                  folderParentId = pin "Pc building";
                  position = 101;
                };

                # ── IT services ───────────────────────────────────────────────────

                "Appuntamenti" = {
                  url = "https://appuntamenti.nicolkrit.ch/";
                  container = 3; # Work
                  workspace = space "Work";
                  folderParentId = pin "IT services";
                  position = 101;
                };

                # ── MK Ticino ─────────────────────────────────────────────────────

                "Tornei" = {
                  url = "https://eventi.nicolkrit.ch/";
                  container = 3; # Work
                  workspace = space "Work";
                  folderParentId = pin "MK Ticino";
                  position = 101;
                };

                # ── University resources ──────────────────────────────────────────

                "iCorsi" = {
                  url = "https://www.icorsi.ch/";
                  container = 4; # University
                  workspace = space "University";
                  folderParentId = pin "University resources";
                  position = 101;
                };
                "Portale Studenti" = {
                  url = "https://portalestudenti.supsi.ch/";
                  container = 4; # University
                  workspace = space "University";
                  folderParentId = pin "University resources";
                  position = 102;
                };
                "Outlook Mail" = {
                  url = "https://outlook.office.com/mail/";
                  container = 4; # University
                  workspace = space "University";
                  folderParentId = pin "University resources";
                  position = 103;
                };
                "Mensa" = {
                  url = "https://menu.1908.ch/usi-supsi#italiano/";
                  container = 4; # University
                  workspace = space "University";
                  folderParentId = pin "University resources";
                  position = 104;
                };

                # ── Personal resources ────────────────────────────────────────────

                "OpenCloud" = {
                  url = "https://opencloud.nicolkrit.ch/";
                  container = 4; # University
                  workspace = space "University";
                  folderParentId = pin "Personal resources";
                  position = 101;
                };

              }
              // headroomPins
            );
      };
    };
}
