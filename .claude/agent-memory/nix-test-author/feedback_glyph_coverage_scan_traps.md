---
name: glyph-coverage-scan-traps
description: Built-output glyph/tofu checks must decode escapes, follow wrapped/link-farm scripts, and prove every drawing source was scanned
metadata:
  type: feedback
---

A glyph-coverage check over built output passed while reading none of the icons (2027-01-01, test-host-font-built).

**Why:** Python icons are written as `\U000f030c` escapes, popup scripts sit behind a binary wrapGApps wrapper (`.name-wrapped` sibling), and linkFarm scripts import siblings never named in any config.

**How to apply:** decode escapes, follow wrapper siblings and link farms, and add a check that each source file's content is among the scanned texts (`drawing-scripts-scanned`). Tools with built-in icon tables (lazygit) need the table read from `pkgs.<tool>.src`.
