# Usage: driftwm-startup CONFIG.json
# Launches the startup apps one after another, places each new window on the canvas and
# then points every monitor's view at its area. Every wait has a timeout.
conf=${1:?missing config}
ipc_tries=${DRIFTWM_STARTUP_IPC_TRIES:-50}
window_tries=${DRIFTWM_STARTUP_WINDOW_TRIES:-60}
poll=${DRIFTWM_STARTUP_POLL:-0.5}
size_tries=${DRIFTWM_STARTUP_SIZE_TRIES:-100}
size_poll=${DRIFTWM_STARTUP_SIZE_POLL:-0.05}

log() { echo "driftwm-startup: $*" >&2; }
msg() { timeout 5 driftwm msg "$@"; }
state() {
  local s
  s=$(msg --json state 2>/dev/null) || return 1
  jq -ce '.Ok.State' <<<"$s" 2>/dev/null
}

wait_ipc() {
  local n
  for ((n = 0; n < ipc_tries; n++)); do
    state >/dev/null && return 0
    sleep "$poll"
  done
  return 1
}

# prints the id of the first window that is not in $1 and whose app_id matches $2
new_window() {
  local before=$1 pattern=$2 s id n
  for ((n = 0; n < window_tries; n++)); do
    sleep "$poll"
    s=$(state) || continue
    id=$(jq -r --argjson b "$before" --arg p "$pattern" '
      first(.windows[] | select((.id as $i | $b | index($i)) == null and (.is_widget | not)
        and ($p == "" or (.app_id | test($p))))) | .id' <<<"$s") || continue
    if [[ -n $id ]]; then
      echo "$id"
      return 0
    fi
  done
  return 1
}

# a window is movable once it is on the screen, which may be a moment after it is listed
retry() {
  local _
  for _ in 1 2 3 4 5 6; do
    msg "$@" 2>/dev/null && return 0
    sleep "$poll"
  done
  log "failed: driftwm msg $*"
  return 1
}

# prints "WIDTH HEIGHT X Y" of window $1 in the state $2, the size as drawn by the app
geometry() { jq -r --argjson i "$1" '.windows[] | select(.id == $i) | "\(.size | join(" ")) \(.position | join(" "))"' <<<"$2"; }
geometry_now() { local s; s=$(state) && geometry "$1" "$s"; }

# whether the positions "X Y" are the same; driftwm rounds the centre of an odd size by up to 1
same_spot() {
  local x1 y1 x2 y2
  read -r x1 y1 <<<"$1"
  read -r x2 y2 <<<"$2"
  [[ -n $y1 && -n $y2 ]] && ((x1 - x2 <= 1 && x2 - x1 <= 1 && y1 - y2 <= 1 && y2 - y1 <= 1))
}

# move only after the resize settles: driftwm centres the drawn size
place() {
  local id=$1 w=$2 h=$3 x=$4 y=$5 size at now n _
  for _ in 1 2 3; do
    if [[ $w != - && $h != - ]] && size=$(retry resize --id "$id" "$w" "$h"); then
      for ((n = 0; n < size_tries; n++)); do
        now=$(geometry_now "$id") || now=""
        [[ $now == "$size "* ]] && break
        sleep "$size_poll"
      done
      ((n < size_tries)) || log "window $id did not take the size $size"
    fi
    [[ $x != - && $y != - ]] || return 0
    at=$(retry move --id "$id" "$x" "$y") || return 0
    sleep "$poll"
    now=$(geometry_now "$id") || now=""
    same_spot "${now#* * }" "$at" && return 0
  done
  log "window $id is not at $x $y: $now"
}

# resize drops a maximize without pulling neighbours back
restore_placed() {
  local id was now
  for id in "${placed[@]}"; do
    was=$(geometry "$id" "$1")
    now=$(geometry_now "$id") || continue
    [[ -n $was && -n $now ]] || continue
    # shellcheck disable=SC2086
    same_spot "${now#* * }" "${was#* * }" || retry move --id "$id" ${was#* * } >/dev/null || true
  done
}

if ! wait_ipc; then
  log "IPC not reachable, giving up"
  exit 1
fi

first=""
placed=()
count=$(jq '.apps | length' "$conf")
for ((i = 0; i < count; i++)); do
  app=$(jq -c ".apps[$i]" "$conf")
  command=$(jq -r '.command' <<<"$app")
  sleep "$(jq -r '.delay' <<<"$app")"
  if ! s=$(state); then
    log "no state before '$command', launching without placement"
    sh -c "$command" &
    continue
  fi
  before=$(jq -c '[.windows[].id]' <<<"$s")
  sh -c "$command" &
  if ! id=$(new_window "$before" "$(jq -r '.appId // ""' <<<"$app")"); then
    log "no window appeared for '$command'"
    continue
  fi
  [[ -n $first ]] || first=$id
  read -r w h x y <<<"$(jq -r '[.width, .height, .x, .y] | map(. // "-") | join(" ")' <<<"$app")"
  place "$id" "$w" "$h" "$x" "$y"
  restore_placed "$s"
  [[ $x == - || $y == - ]] || placed+=("$id")
done

# `camera` acts on the monitor with the pointer: walk the pointer to the wanted one first
is_active() { state | jq -e --arg o "$1" 'any(.outputs[]; .name == $o and .active)' >/dev/null; }
focus_output() {
  local out=$1 dir
  is_active "$out" && return 0
  for dir in left right up down; do
    msg action send-cursor-to-output "$dir" >/dev/null 2>&1 || true
    sleep "$poll"
    is_active "$out" && return 0
  done
  return 1
}

count=$(jq '.cameras | length' "$conf")
for ((i = 0; i < count; i++)); do
  read -r out x y <<<"$(jq -r ".cameras[$i] | \"\(.output) \(.x) \(.y)\"" "$conf")"
  if ! s=$(state) || ! jq -e --arg o "$out" 'any(.outputs[]; .name == $o)' <<<"$s" >/dev/null; then
    log "monitor $out not present, camera skipped"
    continue
  fi
  if ! focus_output "$out"; then
    log "could not move the pointer to $out, camera skipped"
    continue
  fi
  retry camera "$x" "$y" >/dev/null || true
  retry zoom 1 >/dev/null || true
done

if ((count == 0)) && [[ -n $first ]]; then
  retry focus --id "$first" >/dev/null || true
fi
