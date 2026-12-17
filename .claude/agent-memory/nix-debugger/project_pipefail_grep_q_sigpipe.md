---
name: pipefail-grep-q-sigpipe
description: Test scripts under set -o pipefail - `producer | grep -q` fails (141) when grep matches before the producer finishes writing, and `! producer | grep -q` then FALSE-PASSES
metadata:
  type: project
---

In `set -uo pipefail` check scripts, `loop_producer | grep -q pat` returns 141 whenever the matching line is followed by more output (grep exits, the next write gets SIGPIPE). This is deterministic for multi-line producers like a `while read; printf | base64 -d; echo; done` decoder, not a rare race. The negated form `! producer | grep -q pat` then turns the 141 into success, so a "lacks X" assertion passes even when X is present.

**Why:** test-spec-school `log_scripts "$d/log" | grep -q 'apt-get install -y tkgate'` failed 100/100 once rootInit/check calls added lines after the install line (2026-12-17). The checker flagged it as "undetermined" because the scenario output looked correct.

**How to apply:** when a check fails but every visible output is correct, re-run the exact clause under pipefail. Fix by using `grep -q pat <(producer)`, because process-substitution exit codes are ignored. Sweep the other `| grep -q` pipelines in the same script too. Debug recipe: copy the check script into the same test dir with the `trap 'rm -rf "$WORK"' EXIT` line replaced by an echo, run it directly, inspect `$WORK`, then delete the copy (it is untracked). Related: [[test-process-name-traps]]
