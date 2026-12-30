#!/usr/bin/env bash
# Latest run of every workflow on each branch (default: develop main).
# Output: branch, workflow, status, conclusion, sha, run id, event, created.
set -euo pipefail

for branch in "${@:-develop main}"; do
  for b in $branch; do
    gh run list --branch "$b" --limit 100 \
      --json workflowName,status,conclusion,headSha,databaseId,event,createdAt \
      --jq 'map(select(.event != "pull_request"))
            | group_by(.workflowName)
            | map(max_by(.createdAt))
            | .[]
            | ["'"$b"'", .workflowName, .status, (.conclusion // ""), .headSha[0:8], .databaseId, .event, .createdAt]
            | @tsv'
  done
done
