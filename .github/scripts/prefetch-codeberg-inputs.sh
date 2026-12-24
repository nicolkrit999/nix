#!/usr/bin/env bash
# Fetch the codeberg.org flake inputs locked in flake.lock before the tests run.
# codeberg answers HTTP 504 in bursts and Nix does not retry a git fetch, so one
# bad response failed a whole test (runs 51610700063, 51617172545, 51617177806).
# Usage: prefetch-codeberg-inputs.sh [extra nix args...]   (run from the repo root)
set -uo pipefail

# CODEBERG_CACHE (a directory kept by actions/cache): once a source is in it,
# codeberg is not contacted again for this flake.lock.
cache=${CODEBERG_CACHE:-}
if [ -n "$cache" ] && [ -f "$cache/paths" ]; then
  while read -r _ path; do
    nix copy "$@" --no-check-sigs --from "file://$cache" "$path" || echo "cache restore failed for $path"
  done <"$cache/paths"
fi

failed=0
while IFS= read -r locked; do
  url=$(jq -r .url <<<"$locked")
  rev=$(jq -r .rev <<<"$locked")
  # Already restored: a locked flake input then evaluates without any network.
  # (builtins.fetchTree below would still contact codeberg, so skip it.)
  known=$(awk -v r="$rev" '$1 == r { print $2 }' "$cache/paths" 2>/dev/null)
  if [ -n "$known" ] && nix path-info "$@" "$known" >/dev/null 2>&1; then
    echo "cached $url ($rev): $known"
    continue
  fi
  ok=0
  for attempt in 1 2 3 4 5 6; do
    if path=$(LOCKED="$locked" timeout 60 nix eval "$@" --impure --raw \
      --expr '(builtins.fetchTree (builtins.fromJSON (builtins.getEnv "LOCKED"))).outPath'); then
      echo "fetched $url (attempt $attempt): $path"
      if [ -n "$cache" ] && ! grep -qxF "$rev $path" "$cache/paths" 2>/dev/null; then
        nix copy "$@" --to "file://$cache" "$path" && echo "$rev $path" >>"$cache/paths"
      fi
      ok=1
      break
    fi
    echo "attempt $attempt failed for $url"
    sleep 10
  done
  [ "$ok" = 1 ] || failed=1
done < <(jq -c '.nodes[].locked | select(.type? == "git" and (.url | startswith("https://codeberg.org/")))' flake.lock)

exit "$failed"
