---
name: parallel-agents-share-scratchpad
description: Concurrent test-author agents share one session scratchpad; use an own subdirectory or helper scripts get overwritten
metadata:
  type: reference
---

Parallel agents of one session get the same scratchpad path. A generic `run.sh` or `before/` dir written there was overwritten and deleted by another agent mid-task (2027-01-01).

**How to apply:** put helper scripts and logs in a uniquely named subdirectory. Related: [[eval-twins-and-mutation-harness]].
