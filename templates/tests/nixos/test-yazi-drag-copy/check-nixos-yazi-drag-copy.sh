#!/usr/bin/env bash
# Usage:
#   bash check-nixos-yazi-drag-copy.sh

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
export FLAKE_ROOT="${FLAKE_ROOT:-$REPO_ROOT}"

if [[ -z ${YDC_INNER:-} ]]; then
  YDC_INNER=1 exec nix shell --inputs-from "$REPO_ROOT" nixpkgs#jq nixpkgs#bash nixpkgs#coreutils nixpkgs#gnused nixpkgs#gnugrep nixpkgs#python3 nixpkgs#lua5_4 -c bash "$0" "$@"
fi

PASS=0
FAIL=0
record() {
  local label="$1" ok="$2" detail="${3:-}"
  if [[ $ok == 1 ]]; then
    printf '  PASS %s\n' "$label"
    PASS=$((PASS + 1))
  else
    printf '  FAIL %s: %s\n' "$label" "$detail"
    FAIL=$((FAIL + 1))
  fi
}
expect() { if [[ $2 == "$3" ]]; then record "$1" 1; else record "$1" 0 "want <$2>, got <$3>"; fi; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if ! nix eval --json --impure --file "$DIR/01-scenario-yazi-drag-copy.nix" >"$WORK/s.json" 2>"$WORK/err"; then
  cat "$WORK/err" >&2
  echo "FAIL: scenario evaluation"
  exit 1
fi
q() { jq -r "$1" "$WORK/s.json"; }
build() {
  nix build --no-link --print-out-paths "$(q ".$1")^out" 2>"$WORK/$1.err" | head -1
  [[ ${PIPESTATUS[0]} == 0 ]] || cat "$WORK/$1.err" >&2
}

echo "openers"
spread() { [[ $1 =~ %s([^0-9]|$) ]]; }
one_run() { [[ $(q "$1 | length") == 1 ]] && spread "$(q "$1[0]")"; }
for name in copy paste; do
  if one_run ".$name"; then record "$name passes all selected files at once (spread %s)" 1; else record "$name passes all selected files at once (spread %s)" 0 "$(q ".$name")"; fi
done
for old in "ya emit yank" "ya emit paste" "ya emit paste; : %s1"; do
  if spread "$old"; then record "control: '$old' is not a spread" 0 "accepted"; else record "control: '$old' is not a spread" 1; fi
done
expect "copy is a linux-only orphan" '[["linux",true]]' "$(jq -c .copyLinuxOrphan "$WORK/s.json")"
expect "the open rules offer copy and paste" true "$(q .rulesUseCopyPaste)"

mkdir -p "$WORK/stub"
cat >"$WORK/stub/ya" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$OUT/ya"
STUB
cat >"$WORK/stub/wl-copy" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$OUT/wl-args"
cat >>"$OUT/clip"
exit "${WL_RC:-0}"
STUB
chmod +x "$WORK"/stub/*

OUT="$WORK/paste"
mkdir -p "$OUT"
run="$(q '.paste[0]')"
OUT="$OUT" PATH="$WORK/stub:$PATH" sh -c "${run//%s/a b}" >/dev/null 2>&1
expect "paste runs ya emit paste once whatever is selected" "emit paste" "$(cat "$OUT/ya" 2>/dev/null)"

echo "yazi-copy (shipped script, stubbed wl-copy and ya)"
COPY="$(build copyDrv)/bin/yazi-copy"
if [[ ! -x $COPY ]]; then
  record "yazi-copy builds" 0 "no $COPY"
else
  record "yazi-copy builds" 1
  path_line="$(sed -n 's/^export PATH="\(.*\):\$PATH"$/\1/p' "$COPY")"
  missing=""
  for tool in realpath jq wl-copy; do
    (PATH="$path_line" command -v "$tool" >/dev/null 2>&1) || missing+="$tool "
  done
  expect "its own PATH provides realpath, jq and wl-copy" "" "$missing"
  sed '/^export PATH=/d' "$COPY" >"$WORK/yazi-copy.sh"

  F="$WORK/files"
  mkdir -p "$F/a dir"
  names=("plain.txt" "with space.txt" "c#1.txt" "50%.txt" "q?.txt" "ünïcode ✓.txt" $'new\nline.txt')
  for n in "${names[@]}"; do : >"$F/$n"; done
  ln -s nowhere "$F/dangling"

  copy() {
    OUT="$WORK/run-$1"
    rm -rf "$OUT"
    mkdir -p "$OUT"
    shift
    (cd "$F" && OUT="$OUT" PATH="$WORK/stub:$PATH" bash -euo pipefail "$WORK/yazi-copy.sh" "$@") >/dev/null 2>&1
    echo $? >"$OUT/rc"
  }
  decoded() {
    python3 -I -c '
import sys, urllib.parse
data = open(sys.argv[1], "rb").read()
lines = data.split(b"\r\n")
assert lines[-1] == b"" and data.isascii(), "not CRLF terminated ASCII"
for line in lines[:-1]:
    assert line.startswith(b"file:///") and not set(b" #?\n\r") & set(line), line
    sys.stdout.buffer.write(urllib.parse.unquote_to_bytes(line[7:]) + b"\0")
' "$OUT/clip" | base64 -w0
  }
  wanted() { printf '%s\0' "$@" | base64 -w0; }
  yank() { cat "$OUT/ya" 2>/dev/null; }

  paths=()
  for n in "${names[@]}"; do paths+=("$F/$n"); done
  copy many "${paths[@]}" "$F/a dir" "$F/dangling"
  expect "several files, odd names: one CRLF URI each, in order" "$(wanted "${paths[@]}" "$F/a dir" "$F/dangling")" "$(decoded)"
  expect "offered as text/uri-list" "--type text/uri-list" "$(cat "$OUT/wl-args")"
  expect "then one yank" "emit yank" "$(yank)"

  copy single "with space.txt"
  expect "single relative file: absolute URI" "$(wanted "$F/with space.txt")" "$(decoded)"
  expect "single file: yanked once" "emit yank" "$(yank)"

  WL_RC=1 copy fail "$F/plain.txt"
  expect "wl-copy failing: still yanks and exits 0" "emit yank 0" "$(yank) $(cat "$OUT/rc")"

  copy missing "$F/gone" "$F/plain.txt" "$F/gone too"
  expect "missing paths are skipped" "$(wanted "$F/plain.txt")" "$(decoded)"

  copy none "$F/gone"
  expect "nothing left: clipboard untouched, still yanks" "no-clip emit yank" "$([[ -e $OUT/clip ]] || echo no-clip) $(yank)"
fi

echo "drop zones"
MOTIONS="$(build motionsDrv)"
UPSTREAM="$(build upstreamMotionsDrv)"
YSRC="$(build yaziSrcDrv)"
redraw='table.unpack(Dnd:new(self._area):redraw())'
has_redraw() { grep -qF "$redraw" "$1/main.lua"; }
if has_redraw "$MOTIONS"; then record "the configured relative-motions draws the drop zones" 1; else record "the configured relative-motions draws the drop zones" 0 "no Dnd redraw in $MOTIONS/main.lua"; fi
if [[ -f $UPSTREAM/main.lua ]] && ! grep -qF 'Dnd:new(' "$UPSTREAM/main.lua" && grep -qF 'Current.redraw = function' "$UPSTREAM/main.lua"; then
  record "control: upstream still replaces Current.redraw without the drop zones" 1
else
  record "control: upstream still replaces Current.redraw without the drop zones" 0 "upstream calls Dnd or no longer replaces Current.redraw: the patch may be obsolete"
fi
if grep -rqF 'Dnd:new(self._area):redraw()' "$YSRC/yazi-plugin/preset/components/current.lua"; then
  record "yazi's own Current.redraw still draws them this way" 1
else
  record "yazi's own Current.redraw still draws them this way" 0 "current.lua changed"
fi

q .init >"$WORK/init.lua"
if lua "$DIR/zones.lua" "$YSRC/yazi-plugin/preset/components/dnd.lua" "$WORK/init.lua" | tee "$WORK/zones.log"; then
  record "Dnd.layout / Dnd.redraw of init.lua on yazi's own dnd.lua" 1
else
  record "Dnd.layout / Dnd.redraw of init.lua on yazi's own dnd.lua" 0 "see above"
fi

echo "escape"
expect "<Esc> is bound to smart-escape alone" '[["plugin smart-escape"]]' "$(jq -c .esc "$WORK/s.json")"
if lua "$DIR/escape.lua" "$(build escapeDrv)/main.lua"; then record "smart-escape branches" 1; else record "smart-escape branches" 0 "see above"; fi

echo ""
if [[ $FAIL == 0 ]]; then
  echo "All $PASS checks passed."
  exit 0
fi
echo "FAILED $FAIL of $((PASS + FAIL))"
exit 1
