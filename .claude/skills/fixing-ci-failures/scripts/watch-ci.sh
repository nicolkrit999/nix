#!/usr/bin/env bash
# watch-ci.sh <commit-sha> <workflow name>...
# Waits until the named workflows' runs for <sha> finish. Force-cancels a
# superseded run that keeps a newer one of this commit stuck in "pending".
# Exit 0 all succeeded, 1 something did not, 2 usage or a run never appeared.
# Env: STUCK_AFTER (s, 300), INTERVAL (s, 60).
set -euo pipefail

[ $# -ge 2 ] || { echo "usage: $0 <sha> <workflow>..." >&2; exit 2; }
sha=$(git rev-parse "$1")
shift
stuck_after=${STUCK_AFTER:-300}
interval=${INTERVAL:-60}
start=$(date +%s)
declare -A pending_since

runs() {
  gh run list --limit 100 --json databaseId,workflowName,headBranch,headSha,status,conclusion,createdAt
}

while true; do
  now=$(date +%s)
  # A transient API error must not end a multi-hour watch.
  all=$(runs) || { sleep "$interval"; continue; }

  # Stuck check: every run of this commit that has not started.
  while IFS=$'\t' read -r id wf branch created; do
    [ -n "$id" ] || continue
    : "${pending_since[$id]:=$now}"
    [ $((now - pending_since[$id])) -ge "$stuck_after" ] || continue
    for old in $(jq -r --arg wf "$wf" --arg b "$branch" --arg sha "$sha" --arg c "$created" '
        .[] | select(.workflowName == $wf and .headBranch == $b and .headSha != $sha
                     and .status != "completed" and .createdAt < $c) | .databaseId' <<<"$all"); do
      echo "stuck: $wf #$id pending, force-cancelling superseded #$old"
      gh api -X POST "repos/{owner}/{repo}/actions/runs/$old/force-cancel" >/dev/null ||
        echo "could not cancel #$old (it may have just finished)"
    done
    pending_since[$id]=$now
  done < <(jq -r --arg sha "$sha" '
      .[] | select(.headSha == $sha and (.status == "pending" or .status == "queued"))
      | [.databaseId, .workflowName, .headBranch, .createdAt] | @tsv' <<<"$all")

  waiting=0 failed=0 missing=0 report=""
  for wf in "$@"; do
    line=$(jq -r --arg wf "$wf" --arg sha "$sha" '
      [.[] | select(.workflowName == $wf and .headSha == $sha)]
      | if length == 0 then "" else max_by(.createdAt)
        | [.status, (.conclusion // ""), (.databaseId | tostring)] | join(" ") end' <<<"$all")
    if [ -z "$line" ]; then
      missing=1 waiting=1
      report+="$wf: no run yet"$'\n'
      continue
    fi
    read -r status a b <<<"$line"
    if [ "$status" != completed ]; then
      waiting=1
    else
      [ "$a" = success ] || failed=1
      report+="$wf: $a (#$b)"$'\n'
    fi
  done

  if [ "$waiting" = 0 ]; then
    printf '%s' "$report"
    exit "$failed"
  fi
  if [ "$missing" = 1 ] && [ $((now - start)) -ge $((stuck_after * 2)) ]; then
    printf '%s' "$report"
    exit 2
  fi
  sleep "$interval"
done
