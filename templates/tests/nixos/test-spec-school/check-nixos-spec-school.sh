#!/usr/bin/env bash
# School specialisation checks on two from-scratch fixture hosts (desktop-like and laptop-like), eval only.
#
# Usage:
#   bash check-nixos-spec-school.sh

set -uo pipefail
# Full stderr of every failing nix call goes into the test log (CI artifact + local
# ~/.local/state/nix-tests/); a no-op unless run via run-test.py. See the file.
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../../.." && pwd)"
export FLAKE_ROOT="${FLAKE_ROOT:-$REPO_ROOT}"
if [[ -z ${SCHOOL_TEST_TOOLS:-} ]] && ! { command -v jq && command -v rsync && command -v git && command -v findmnt && command -v install; } >/dev/null; then
  SCHOOL_TEST_TOOLS=1 exec nix shell --inputs-from "$REPO_ROOT" nixpkgs#jq nixpkgs#rsync nixpkgs#git nixpkgs#util-linux nixpkgs#gnugrep nixpkgs#coreutils -c bash "$0" "$@"
fi
SCENARIO="$DIR/01-scenario-spec-school.nix"
HOSTS=(nixos-desktop nixos-laptop)

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BOLD='\033[1m'; DIM='\033[2m'; NC='\033[0m'

PASS=0
FAIL=0
declare -a FAILURES=()

pass() { printf "${GREEN}✓ ok${NC}\n"; PASS=$((PASS + 1)); }
fail() { printf "${RED}✗ fail${NC}\n"; FAIL=$((FAIL + 1)); FAILURES+=("$1|$2"); }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
UNDEFINED="$WORK/undefined-commands"
command_not_found_handle() { echo "$1" >>"$UNDEFINED"; echo "command not found: $1" >&2; return 127; }
DEEP_TEXT=

for h in "${HOSTS[@]}"; do
  (
    export HOST=$h
    nix eval --raw --impure --file "$SCENARIO" report >"$WORK/$h.report" 2>"$WORK/$h.err" &&
      nix eval --raw --impure --file "$SCENARIO" scripts >"$WORK/$h.scripts" 2>>"$WORK/$h.err" &&
      nix eval --raw --impure --file "$SCENARIO" drvs >"$WORK/$h.drvs" 2>>"$WORK/$h.err" &&
      nix eval --raw --impure --file "$SCENARIO" sync >"$WORK/$h.sync" 2>>"$WORK/$h.err"
    echo $? >"$WORK/$h.rc"
  ) &
done
wait

unstore_bin() { sed -E 's#/nix/store/[a-z0-9]{32}-[^/ ]+/bin/([A-Za-z0-9_.+-]+)#\1#g'; }
drv_text() { nix derivation show "$1" | jq -r '.derivations | to_entries[0].value.structuredAttrs.text'; }

write_stubs() {
  cat >"$WORK/stubs.sh" <<'STUBS'
timeout() {
  while :; do
    case $1 in
      -k) shift 2 ;;
      -*) shift ;;
      [0-9]*) shift ;;
      *) break ;;
    esac
  done
  "$@"
}
distrobox_stub() {
  local sub=$1 a script="" extra=0 seen=0 name="" image="" yes=0
  shift
  [ -e "/proc/$BASHPID/fd/9" ] && printf '%s\n' "$sub" >>"$STUB_DIR/fd9leak"
  case $sub in
    create)
      while [ $# -gt 0 ]; do
        case $1 in
          --name) name=$2; shift ;;
          --image) image=$2; shift ;;
          --yes) yes=1 ;;
        esac
        shift
      done
      printf 'create %s %s %s\n' "$name" "$image" "$yes" >>"$STUB_DIR/calls"
      [ -n "$name" ] && touch "$STUB_DIR/c.$name"
      ;;
    rm)
      printf 'rm %s\n' "$1" >>"$STUB_DIR/calls"
      if [ -e "$STUB_DIR/rmfail" ]; then echo "rm: stub failure" >&2; return 1; fi
      rm -f "$STUB_DIR/c.$1" "$STUB_DIR/inst.$1"
      ;;
    enter)
      local cont=$1
      for a in "$@"; do
        if [ $seen = 1 ]; then script=$a; seen=2
        elif [ $seen = 2 ]; then extra=$((extra + 1))
        elif [ "$a" = -c ]; then seen=1; fi
      done
      if [ $seen = 0 ]; then
        printf 'enter-true %s\n' "$*" >>"$STUB_DIR/calls"
        [ -z "${STUB_ENTER_TRUE_SIG:-}" ] || kill -"$STUB_ENTER_TRUE_SIG" $$
        return "${STUB_ENTER_TRUE_RC:-0}"
      fi
      printf 'enter %s %s %s %s\n' "$#" "$extra" "$(printf %s "$script" | base64 -w0)" "$(printf %s "${!#}" | base64 -w0)" >>"$STUB_DIR/log"
      case $script in
        *"apt-get install"*)
          [ -z "${STUB_APT_SIG:-}" ] || kill -"$STUB_APT_SIG" $$
          [ -z "${STUB_APT_RC:-}" ] || return "$STUB_APT_RC"
          ;;
      esac
      case $script in *bsdtar*) [ -r "${!#}" ] && cp -- "${!#}" "$STUB_DIR/rpm-seen" ;; esac
      case $script in
        "command -v"* | "test -x"*)
          printf 'check %s\n' "$cont" >>"$STUB_DIR/calls"
          [ -e "$STUB_DIR/inst.$cont" ]
          return
          ;;
        *bsdtar* | *"apt-get install"*)
          [ -e "$STUB_DIR/install-noop" ] || touch "$STUB_DIR/inst.$cont"
          ;;
      esac
      ;;
  esac
  return 0
}
podman_stub() {
  case $1 in
    container) [ -e "$STUB_DIR/c.$3" ] ;;
    inspect)
      printf 'inspect %s\n' "$4" >>"$STUB_DIR/calls"
      [ -e "$STUB_DIR/mounts.$4" ] || return 0
      case $3 in
        *'eq .Type "bind"'*) sed -n 's/^bind //p' "$STUB_DIR/mounts.$4" ;;
        *) sed 's/^[a-z]* //' "$STUB_DIR/mounts.$4" ;;
      esac
      return 0
      ;;
    exec) printf 'exec %s 0 %s %s\n' "$#" "$(printf %s "${!#}" | base64 -w0)" "$(printf %s "${!#}" | base64 -w0)" >>"$STUB_DIR/log" ;;
    *) printf 'podman %s\n' "$*" >>"$STUB_DIR/calls" ;;
  esac
}
STUBS
  cat >"$WORK/deep-stubs.sh" <<'STUBS'
podman_stub() { [ "${STUB_HAVE:-0}" = 1 ]; }
distrobox_stub() { return "${STUB_ENTER_RC:-1}"; }
STUBS
}

rewrite_stubs() {
  sed -E -e "s#/nix/store/[a-z0-9]{32}-school-sqldeveloper-rpm-resolve#$3#g" \
    -e "s#/nix/store/[a-z0-9]{32}-school-stage-file#$4#g" \
    -e 's#/nix/store/[a-z0-9]{32}-(coreutils|gnugrep|util-linux)[^/ ]*/bin/##g' \
    -e 's#/nix/store/[a-z0-9]+-(distrobox|podman)[^/ ]*/bin/(distrobox|podman)#\2_stub#g' "$1" >"$2"
}

make_findmnt_stub() {
  mkdir -p "$1"
  printf '#!/bin/sh\nprintf "%%s\\n" %s\n' "$2" >"$1/findmnt"
  chmod +x "$1/findmnt"
}

prepare_resolver() {
  local drv=$1
  {
    echo '#!/usr/bin/env bash'
    echo 'command -v systemd-escape >/dev/null || systemd-escape() { echo unit; }'
    drv_text "$drv" | tail -n +2 | unstore_bin
  } >"$WORK/$h.resolve.sh"
  chmod +x "$WORK/$h.resolve.sh"
}

prepare_stage() {
  local drv=$1
  {
    echo '#!/usr/bin/env bash'
    drv_text "$drv" | tail -n +2 | unstore_bin | sed '/^export PATH=/d'
  } >"$WORK/$h.stage.sh"
  chmod +x "$WORK/$h.stage.sh"
}

run_resolve() {
  local gen=$1 fs=${2:-} bin
  bin=$(mktemp -d "$WORK/rbin.XXXXXX")
  [[ -n $fs ]] && make_findmnt_stub "$bin" "$fs"
  RESOLVE_OUT=$(env ${RESOLVE_STAGE:+"SCHOOL_STAGE_DIR=$RESOLVE_STAGE"} PATH="$bin:$PATH" HOME="$WORK/$h.rhome" SCHOOL_OPENCLOUD_GENERAL_DIR="$gen" SCHOOL_RPM_MOUNT_TRIES=1 SCHOOL_RPM_MOUNT_SLEEP=0 bash "$WORK/$h.resolve.sh" 2>"$bin/err")
  RESOLVE_RC=$?
  RESOLVE_ERR=$(cat "$bin/err")
}

run_setup_scenario() {
  local tag=$1 gen=$2 fs=$3 d="$WORK/$h.stub.$1"
  mkdir -p "$d/home" "$d/bin"
  cp "$WORK/stubs.sh" "$d/stubs.sh"
  : >"$d/log"
  : >"$d/calls"
  [[ -n $fs ]] && make_findmnt_stub "$d/bin" "$fs"
  [[ -n ${SETUP_PRE:-} ]] && eval "$SETUP_PRE"
  rewrite_stubs "$WORK/$h.d/school-distrobox-setup" "$d/setup.sh" "$WORK/$h.resolve.sh" "$WORK/$h.stage.sh"
  env "${SETUP_ENV[@]}" STUB_DIR="$d" HOME="$d/home" PATH="$d/bin:$PATH" SCHOOL_OPENCLOUD_GENERAL_DIR="$gen" SCHOOL_RPM_MOUNT_TRIES=1 SCHOOL_RPM_MOUNT_SLEEP=0 \
    bash -c 'source "$1"; source "$2"' _ "$d/stubs.sh" "$d/setup.sh" >"$d/out" 2>&1
  echo $? >"$d/rc"
}
SETUP_ENV=()
SETUP_PRE=""
RESOLVE_STAGE=""

log_stats() {
  local kind argc extra b64 last text lastp
  N=0 BAD=0 RPMSEEN=0 FOUND=0 ORIGSEEN=0
  while read -r kind argc extra b64 last; do
    N=$((N + 1))
    text=$(printf %s "$b64" | base64 -d)
    lastp=$(printf %s "$last" | base64 -d)
    if [[ $kind == enter ]]; then
      if [[ $extra -eq 0 && $argc -ne 5 ]] || [[ $extra -ne 0 && ($extra -ne 2 || $argc -ne 7 || $lastp != "$2") ]]; then BAD=$((BAD + 1)); fi
      if [[ $extra -eq 2 && $lastp == "$2" && $text == *bsdtar* ]]; then RPMSEEN=$((RPMSEEN + 1)); fi
      if [[ -n ${3:-} && $extra -eq 2 && $lastp == "$3" ]]; then ORIGSEEN=$((ORIGSEEN + 1)); fi
      if [[ $text == *"sed -i"* && $text == *"grep -q 'SetJavaHome'"* && $argc -eq 5 ]]; then FOUND=1; fi
    elif [[ $argc -ne 7 ]]; then
      BAD=$((BAD + 1))
    fi
  done <"$1"
}

log_scripts() {
  local kind argc extra b64 last
  while read -r kind argc extra b64 last; do printf %s "$b64" | base64 -d; echo; done <"$1"
}

file_lacks() { ! grep -qE "$1" "$2"; }
out_has() { grep -qF -- "$1" "$2"; }
out_lacks() { ! grep -qF -- "$1" "$2"; }

pre_ctr() {
  touch "$d/c.$1"
  [[ ${2:-} == noinst ]] || touch "$d/inst.$1"
  printf 'bind %s\n' "$d/home" >"$d/mounts.$1"
}
pre_marker() {
  mkdir -p "$d/home/.cache/school-distrobox/state"
  : >"$d/home/.cache/school-distrobox/state/$1"
}
wait_cmdline() { local i; for i in $(seq 1 100); do tr '\0' ' ' <"/proc/$1/cmdline" 2>/dev/null | grep -q "$2" && return 0; sleep 0.05; done; return 1; }
wait_locked() { local i; for i in $(seq 1 100); do flock -n "$1" true 2>/dev/null || return 0; sleep 0.05; done; return 1; }
pre_lock_live() {
  local st="$d/home/.cache/school-distrobox/state"
  mkdir -p "$st"
  # flock -w, not -n: wait_locked below probes the same lock with flock -n, and a holder that
  # lost that probe race would exit and leave nothing holding the lock (flaky 'clear during setup').
  bash -c 'exec 9>>"$1" && flock -w 10 9 && exec sleep 120' _ "$st/setup.lock" &
  echo $! >"$d/livepid"
  wait_locked "$st/setup.lock" || echo "pre_lock_live: the holder never took $st/setup.lock" >&2
  cp "$d/livepid" "$st/setup.pid"
}
pre_lock_dead() {
  pre_lock_live
  kill_live "$d"
  flock -n "$d/home/.cache/school-distrobox/state/setup.lock" true
}
pre_lock_unopenable() {
  mkdir -p "$d/home/.cache/school-distrobox/state/setup.lock"
}
kill_live() { [[ -s $1/livepid ]] && kill "$(cat "$1/livepid")" 2>/dev/null; wait 2>/dev/null; return 0; }
nstate() { find "$1/home/.cache/school-distrobox/state" -mindepth 1 ! -name setup.lock ! -name setup.pid 2>/dev/null | wc -l; }
state_of() { printf '%s' "$1/home/.cache/school-distrobox/state"; }
staged_files() { find "$1/home/.cache" -type f ! -path '*/state/*' 2>/dev/null; }
ncalls() { grep -cxF -- "$1" "$2/calls" || true; }
nout() { grep -cF -- "$1" "$2/out" || true; }

run_clear_scenario() {
  local tag=$1 d="$WORK/$h.clear.$1"
  mkdir -p "$d/home" "$d/bin"
  cp "$WORK/stubs.sh" "$d/stubs.sh"
  : >"$d/log"
  : >"$d/calls"
  [[ -n ${SETUP_PRE:-} ]] && eval "$SETUP_PRE"
  rewrite_stubs "$WORK/$h.d/school-distrobox-clear" "$d/clear.sh" x y
  env STUB_DIR="$d" HOME="$d/home" PATH="$d/bin:$PATH" bash -c 'source "$1"; source "$2"' _ "$d/stubs.sh" "$d/clear.sh" >"$d/out" 2>&1
  echo $? >"$d/rc"
}

pre_clear_full() {
  pre_ctr school-ubuntu
  pre_ctr school-arch
  mkdir -p "$d/home/distrobox-bin"
  : >"$d/home/distrobox-bin/tkgate"
  pre_marker school-ubuntu.initializing
  pre_marker tkgate.installing
  ln -s 99999 "$d/home/.cache/school-distrobox/state/lock"
  : >"$d/home/.cache/school-distrobox/state/setup.lock"
  echo 4242 >"$d/home/.cache/school-distrobox/state/setup.pid"
}

interrupt_case() {
  local tag=$1 gen=$2
  shift 2
  SETUP_ENV=(--default-signal=INT,TERM "$@")
  run_setup_scenario "$tag" "$gen" ext4
  SETUP_ENV=()
  d="$WORK/$h.stub.$tag"
}

interrupted_at_init() {
  [[ $(cat "$d/rc") -eq $1 && $(grep -c '^enter-true ' "$d/calls") -eq 1 && $(grep -c '^create ' "$d/calls") -eq 1 && ! -s $d/log && -e $(state_of "$d")/school-ubuntu.initializing ]] &&
    out_lacks "FAILED" "$d/out" && flock -n "$(state_of "$d")/setup.lock" true
}

interrupt_checks() {
  local gen=$1 d sig rc
  for sig in INT:130 TERM:143; do
    rc=${sig#*:}
    sig=${sig%:*}
    interrupt_case "sig$sig" "$gen" STUB_ENTER_TRUE_SIG="$sig" STUB_ENTER_TRUE_RC=1
    printf "  %-70s " "setup, SIG$sig during a step that then exits 1: exit $rc, nothing further runs, marker stays, lock free"
    if interrupted_at_init "$rc"; then pass
    else fail "$h: setup SIG$sig" "rc=$(cat "$d/rc"); calls: $(tr '\n' ';' <"$d/calls"); $(tail -3 "$d/out" | tr '\n' ' ')"; fi
    interrupt_case "rc$rc" "$gen" STUB_ENTER_TRUE_RC="$rc"
    printf "  %-70s " "setup, a step ending with $rc: 'interrupted (exit $rc)', exit $rc, nothing further runs, marker stays"
    if interrupted_at_init "$rc" && out_has "interrupted (exit $rc), stopping" "$d/out"; then pass
    else fail "$h: setup step rc $rc" "rc=$(cat "$d/rc"); calls: $(tr '\n' ';' <"$d/calls"); $(tail -3 "$d/out" | tr '\n' ' ')"; fi
  done

  interrupt_case initfail "$gen" STUB_ENTER_TRUE_RC=1
  printf "  %-70s " "control: a step exiting 1 without a signal does not abort: both tools tried, both FAILED, exit 1"
  if [[ $(cat "$d/rc") -eq 1 && $(grep -c '^enter-true ' "$d/calls") -eq 2 && $(nout "FAILED to initialise" "$d") -eq 2 && ! -s $d/log && -e $(state_of "$d")/school-ubuntu.initializing && -e $(state_of "$d")/school-arch.initializing ]] && out_lacks "interrupted" "$d/out"; then pass
  else fail "$h: setup init failure" "rc=$(cat "$d/rc"); calls: $(tr '\n' ';' <"$d/calls"); $(tail -4 "$d/out" | tr '\n' ' ')"; fi

  interrupt_case sigapt "$gen" STUB_APT_SIG=INT STUB_APT_RC=100
  printf "  %-70s " "setup, Ctrl-C during an install that swallows it (exit 100): exit 130, .installing stays, no next tool"
  if [[ $(cat "$d/rc") -eq 130 && -e $(state_of "$d")/tkgate.installing && $(grep -c '^create ' "$d/calls") -eq 1 ]] && out_lacks "FAILED to install" "$d/out"; then pass
  else fail "$h: setup SIGINT in install" "rc=$(cat "$d/rc"); calls: $(tr '\n' ';' <"$d/calls"); $(tail -3 "$d/out" | tr '\n' ' ')"; fi
  interrupt_case aptfail "$gen" STUB_APT_RC=100
  printf "  %-70s " "control: the same exit 100 without a signal is FAILED (exit 1) and the next tool is still installed"
  if [[ $(cat "$d/rc") -eq 1 && -e $(state_of "$d")/tkgate.installing ]] && out_has "FAILED to install tkgate" "$d/out" && out_has "oracle-sqldeveloper installed and verified" "$d/out"; then pass
  else fail "$h: setup install failure" "rc=$(cat "$d/rc"); $(tail -4 "$d/out" | tr '\n' ' ')"; fi
}

setup_distrobox_checks() {
  local gen=$1 dA=$2 d p
  local U=school-ubuntu A=school-arch

  d="$dA"
  printf "  %-70s " "setup, fresh: create --name <c> --image <registry/...> --yes for both containers, in order, once each"
  if [[ $(ncalls "create $U docker.io/library/ubuntu:latest 1" "$d") -eq 1 && $(ncalls "create $A docker.io/library/archlinux:latest 1" "$d") -eq 1 && $(grep -c '^create ' "$d/calls") -eq 2 ]]; then pass
  else fail "$h: setup create args" "calls: $(grep '^create ' "$d/calls" | tr '\n' ';')"; fi
  printf "  %-70s " "setup, fresh: step 3 waits with 'distrobox enter <c> -- true' (under timeout) for each container, no podman start/stop/inspect, no rm"
  if [[ $(grep -c '^enter-true school-ubuntu -- true$' "$d/calls") -eq 1 && $(grep -c '^enter-true school-arch -- true$' "$d/calls") -eq 1 ]] && ! grep -qE '^(podman |inspect |rm )' "$d/calls" && grep -qF 'timeout --foreground -k 10 1800' "$d/setup.sh"; then pass
  else fail "$h: setup init wait" "calls: $(tr '\n' ';' <"$d/calls")"; fi
  printf "  %-70s " "setup, fresh: both tools are verified after the install (check runs before and after), log lines carry [HH:MM:SS]"
  if out_has "tkgate installed and verified" "$d/out" && out_has "oracle-sqldeveloper installed and verified" "$d/out" && grep -qE '^\[[0-9]{2}:[0-9]{2}:[0-9]{2}\] step 4/4: installing tkgate' "$d/out" && [[ $(ncalls "check $U" "$d") -eq 2 && $(ncalls "check $A" "$d") -eq 2 ]]; then pass
  else fail "$h: setup verify" "$(tail -6 "$d/out" | tr '\n' ' '); checks: $(grep -c '^check' "$d/calls")"; fi
  printf "  %-70s " "setup, fresh success: no marker and no old lock symlink left; setup.pid holds a pid; setup.lock is free again (no leaked holder)"
  if [[ $(nstate "$d") -eq 0 && -f $(state_of "$d")/setup.lock && $(cat "$(state_of "$d")/setup.pid") =~ ^[0-9]+$ ]] && flock -n "$(state_of "$d")/setup.lock" true; then pass
  else fail "$h: setup state clean" "left: $(ls -A "$(state_of "$d")" | tr '\n' ' '); pid=$(cat "$(state_of "$d")/setup.pid" 2>&1)"; fi
  printf "  %-70s " "setup, fresh: fd 9 (the lock) is closed in every distrobox call, so the containers podman starts never hold it"
  if [[ ! -e $d/fd9leak ]]; then pass; else fail "$h: setup fd 9 leak" "distrobox called with fd 9 open: $(sort -u "$d/fd9leak" | tr '\n' ' ')"; fi

  SETUP_PRE='pre_ctr school-ubuntu; pre_ctr school-arch'
  run_setup_scenario healthy "$gen" ext4
  d="$WORK/$h.stub.healthy"
  printf "  %-70s " "setup, healthy containers with the tools installed: nothing recreated, nothing reinstalled, both skipped, exit 0"
  if [[ $(cat "$d/rc") -eq 0 && $(nout "already installed and verified, skipping" "$d") -eq 2 && $(nout "container already created, skipping" "$d") -eq 2 ]] && ! grep -qE '^(create|rm|podman) ' "$d/calls" && ! grep -qE 'bsdtar|apt-get install|pacman' <(log_scripts "$d/log") && [[ -z $(staged_files "$d") ]]; then pass
  else fail "$h: setup healthy" "rc=$(cat "$d/rc"); calls: $(tr '\n' ';' <"$d/calls"); $(tail -4 "$d/out" | tr '\n' ' ')"; fi
  printf "  %-70s " "setup, healthy: the stale-mount probe ran (podman inspect per container) but started and stopped nothing"
  if [[ $(ncalls "inspect $U" "$d") -eq 1 && $(ncalls "inspect $A" "$d") -eq 1 ]] && ! grep -qE '^podman ' "$d/calls"; then pass
  else fail "$h: setup healthy inspect" "calls: $(tr '\n' ';' <"$d/calls")"; fi

  SETUP_PRE='pre_ctr school-ubuntu; pre_ctr school-arch; printf "bind %s\nbind %s\n" "$d/home" "$d/gone/nix/store/x-distrobox/bin/distrobox" >"$d/mounts.school-ubuntu"'
  run_setup_scenario stale "$gen" ext4
  d="$WORK/$h.stub.stale"
  printf "  %-70s " "setup, a bind-mount source that no longer exists: that container is removed and recreated, the other is untouched"
  if [[ $(cat "$d/rc") -eq 0 && $(ncalls "rm $U" "$d") -eq 1 && $(ncalls "create $U docker.io/library/ubuntu:latest 1" "$d") -eq 1 && $(ncalls "rm $A" "$d") -eq 0 && $(grep -c '^create ' "$d/calls") -eq 1 ]] && out_has "refers to files that are gone" "$d/out" && out_has "missing: $d/gone/nix/store/x-distrobox/bin/distrobox" "$d/out"; then pass
  else fail "$h: setup stale mount" "rc=$(cat "$d/rc"); calls: $(tr '\n' ';' <"$d/calls"); $(tail -6 "$d/out" | tr '\n' ' ')"; fi
  printf "  %-70s " "setup, stale mount: the recreated container is reinstalled, the healthy one is skipped, no podman start/stop"
  if out_has "tkgate installed and verified" "$d/out" && out_has "oracle-sqldeveloper already installed and verified, skipping" "$d/out" && ! grep -qE '^podman ' "$d/calls" && [[ $(nstate "$d") -eq 0 ]]; then pass
  else fail "$h: setup stale reinstall" "$(tail -6 "$d/out" | tr '\n' ' ')"; fi

  SETUP_PRE='pre_ctr school-ubuntu; pre_ctr school-arch; printf "volume %s\n" "$d/gone/volumes/x/_data" >>"$d/mounts.school-ubuntu"'
  run_setup_scenario volume "$gen" ext4
  d="$WORK/$h.stub.volume"
  printf "  %-70s " "setup, a volume mount whose source is unreadable (not a bind mount): the container is NOT stale, nothing removed or recreated"
  if [[ $(cat "$d/rc") -eq 0 && $(ncalls "inspect $U" "$d") -eq 1 ]] && ! grep -qE '^(create|rm) ' "$d/calls" && out_lacks "refers to files that are gone" "$d/out" && out_has "container already created, skipping" "$d/out"; then pass
  else fail "$h: setup volume mount" "rc=$(cat "$d/rc"); calls: $(tr '\n' ';' <"$d/calls"); $(tail -4 "$d/out" | tr '\n' ' ')"; fi

  SETUP_PRE='pre_ctr school-ubuntu; pre_ctr school-arch; pre_marker school-ubuntu.initializing'
  run_setup_scenario initmarker "$gen" ext4
  d="$WORK/$h.stub.initmarker"
  printf "  %-70s " "setup, left-over .initializing marker (killed run): container removed and recreated, marker cleared, the other untouched"
  if [[ $(cat "$d/rc") -eq 0 && $(ncalls "rm $U" "$d") -eq 1 && $(ncalls "create $U docker.io/library/ubuntu:latest 1" "$d") -eq 1 && $(ncalls "rm $A" "$d") -eq 0 && $(grep -c '^create ' "$d/calls") -eq 1 && $(nstate "$d") -eq 0 ]] && out_has "previous run did not finish initialising school-ubuntu" "$d/out" && out_has "tkgate installed and verified" "$d/out"; then pass
  else fail "$h: setup init marker" "rc=$(cat "$d/rc"); calls: $(tr '\n' ';' <"$d/calls"); state: $(nstate "$d")"; fi

  SETUP_PRE='pre_ctr school-ubuntu; pre_ctr school-arch; pre_marker tkgate.installing'
  run_setup_scenario instmarker "$gen" ext4
  d="$WORK/$h.stub.instmarker"
  printf "  %-70s " "setup, left-over .installing marker: the install is repeated (no recreate), marker cleared, the other tool skipped"
  if [[ $(cat "$d/rc") -eq 0 ]] && out_has "the previous install of tkgate did not finish, repeating it" "$d/out" && grep -q 'apt-get install -y tkgate' <(log_scripts "$d/log") && ! grep -qE '^(create|rm) ' "$d/calls" && out_has "oracle-sqldeveloper already installed and verified, skipping" "$d/out" && [[ $(nstate "$d") -eq 0 ]]; then pass
  else fail "$h: setup install marker" "rc=$(cat "$d/rc"); calls: $(tr '\n' ';' <"$d/calls"); state: $(ls -A "$d/home/.cache/school-distrobox/state" | tr '\n' ' ')"; fi

  SETUP_PRE='touch "$d/install-noop"'
  run_setup_scenario verifyfail "$gen" ext4
  d="$WORK/$h.stub.verifyfail"
  printf "  %-70s " "setup, installer exits 0 but the tool is not there: verification fails, exit 1, .installing markers stay"
  if [[ $(cat "$d/rc") -eq 1 && $(nout "install finished but the verification check does not pass" "$d") -eq 2 ]] && out_lacks "installed and verified" "$d/out" && out_has "tool(s) failed to provision" "$d/out" && [[ -e $d/home/.cache/school-distrobox/state/tkgate.installing && -e $d/home/.cache/school-distrobox/state/oracle-sqldeveloper.installing ]]; then pass
  else fail "$h: setup verification" "rc=$(cat "$d/rc"); $(tail -5 "$d/out" | tr '\n' ' ')"; fi

  SETUP_PRE='pre_ctr school-ubuntu; pre_marker school-ubuntu.initializing; touch "$d/rmfail"'
  run_setup_scenario rmfail "$gen" ext4
  d="$WORK/$h.stub.rmfail"
  printf "  %-70s " "setup, the container cannot be removed: FAILED line, exit 1, no create over it, marker kept, the other tool still provisioned"
  if [[ $(cat "$d/rc") -eq 1 ]] && out_has "FAILED to remove school-ubuntu" "$d/out" && ! grep -q "^create $U" "$d/calls" && [[ -e $d/home/.cache/school-distrobox/state/school-ubuntu.initializing ]] && out_has "oracle-sqldeveloper installed and verified" "$d/out"; then pass
  else fail "$h: setup rm failure" "rc=$(cat "$d/rc"); calls: $(tr '\n' ';' <"$d/calls"); $(tail -5 "$d/out" | tr '\n' ' ')"; fi

  SETUP_PRE='pre_lock_live'
  run_setup_scenario locklive "$gen" ext4
  d="$WORK/$h.stub.locklive"
  p=$(cat "$d/livepid")
  printf "  %-70s " "setup, setup.lock flock held by a live process: exit 4, 'already running', nothing done, setup.pid and holder untouched"
  if [[ $(cat "$d/rc") -eq 4 && $(nout "already running" "$d") -eq 1 && ! -s $d/calls && -z $(cat "$d/log") && $(cat "$(state_of "$d")/setup.pid") == "$p" && $(nstate "$d") -eq 0 ]] && kill -0 "$p" 2>/dev/null; then pass
  else fail "$h: setup live lock" "rc=$(cat "$d/rc"); $(tail -3 "$d/out" | tr '\n' ' '); pid=$(cat "$(state_of "$d")/setup.pid" 2>&1)"; fi
  kill_live "$d"

  SETUP_PRE='pre_lock_dead'
  run_setup_scenario lockdead "$gen" ext4
  d="$WORK/$h.stub.lockdead"
  p=$(cat "$d/livepid")
  printf "  %-70s " "setup, holder died (lock file and old setup.pid left, flock free): run succeeds (exit 0), setup.pid rewritten, no takeover logic"
  if [[ $(cat "$d/rc") -eq 0 && $(nout "already running" "$d") -eq 0 && $(nstate "$d") -eq 0 && $(cat "$(state_of "$d")/setup.pid") =~ ^[0-9]+$ && $(cat "$(state_of "$d")/setup.pid") != "$p" ]]; then pass
  else fail "$h: setup dead holder" "rc=$(cat "$d/rc"); $(tail -3 "$d/out" | tr '\n' ' '); pid=$(cat "$(state_of "$d")/setup.pid" 2>&1)"; fi

  SETUP_PRE='pre_lock_unopenable'
  run_setup_scenario lockopen "$gen" ext4
  d="$WORK/$h.stub.lockopen"
  printf "  %-70s " "setup, setup.lock cannot be opened (a directory): exit 1, 'cannot open', nothing done"
  if [[ $(cat "$d/rc") -eq 1 && $(nout "cannot open" "$d") -eq 1 && ! -s $d/calls && -z $(cat "$d/log") ]]; then pass
  else fail "$h: setup unopenable lock" "rc=$(cat "$d/rc"); $(tail -3 "$d/out" | tr '\n' ' ')"; fi
  SETUP_PRE=""

  SETUP_PRE='cp -a "$dA/home/.cache" "$d/home/"'
  run_setup_scenario reuse "$WORK/$h.stubcase/plain" ""
  d="$WORK/$h.stub.reuse"
  printf "  %-70s " "setup, OpenCloud unmounted but the kept staged RPM exists: SQL Developer installs from it (exit 0, not blocked)"
  if [[ $(cat "$d/rc") -eq 0 && -f $d/rpm-seen && $(cat "$d/rpm-seen") == rpm-bytes ]] && out_lacks "not mounted" "$d/out" && out_has "installer file: $d/home/.cache/school-distrobox/sqldeveloper-1.2.3.noarch.rpm" "$d/out"; then pass
  else fail "$h: setup kept rpm reuse" "rc=$(cat "$d/rc"); $(tail -4 "$d/out" | tr '\n' ' ')"; fi
  SETUP_PRE=""
}

clear_checks() {
  local d p
  SETUP_PRE='pre_clear_full'
  run_clear_scenario full
  d="$WORK/$h.clear.full"
  local st
  st=$(state_of "$d")
  printf "  %-70s " "clear: removes both containers, the exported binaries, the markers and the old lock symlink, keeps setup.lock and setup.pid, exit 0"
  if [[ $(cat "$d/rc") -eq 0 && $(ncalls "rm school-ubuntu" "$d") -eq 1 && $(ncalls "rm school-arch" "$d") -eq 1 && ! -e $d/c.school-ubuntu && ! -e $d/c.school-arch && -z $(ls -A "$d/home/distrobox-bin") && $(nstate "$d") -eq 0 && ! -L $st/lock && -f $st/setup.lock && $(cat "$st/setup.pid") == 4242 ]] && out_has "Removed:" "$d/out" && out_has "setup progress markers" "$d/out"; then pass
  else fail "$h: clear full" "rc=$(cat "$d/rc"); state: $(ls -A "$st" | tr '\n' ' '); $(tail -5 "$d/out" | tr '\n' ' ')"; fi
  printf "  %-70s " "clear, fd 9 (the lock) is closed in every distrobox call"
  if [[ ! -e $d/fd9leak ]]; then pass; else fail "$h: clear fd 9 leak" "distrobox called with fd 9 open: $(sort -u "$d/fd9leak" | tr '\n' ' ')"; fi

  SETUP_PRE='pre_clear_full; touch "$d/rmfail"'
  run_clear_scenario rmfail
  d="$WORK/$h.clear.rmfail"
  printf "  %-70s " "clear, a container cannot be removed: exit 1, FAILED line, containers and progress markers stay"
  if [[ $(cat "$d/rc") -eq 1 ]] && out_has "FAILED to remove container school-ubuntu" "$d/out" && out_lacks "setup progress markers" "$d/out" && [[ -e $d/c.school-ubuntu && -e $d/home/.cache/school-distrobox/state/school-ubuntu.initializing ]]; then pass
  else fail "$h: clear rm failure" "rc=$(cat "$d/rc"); $(tail -5 "$d/out" | tr '\n' ' ')"; fi

  SETUP_PRE='pre_clear_full; pre_lock_live'
  run_clear_scenario locklive
  d="$WORK/$h.clear.locklive"
  p=$(cat "$d/livepid")
  printf "  %-70s " "clear while a setup holds the flock: exit 4, nothing removed (containers, binaries, markers, old lock, setup.pid intact)"
  if [[ $(cat "$d/rc") -eq 4 && ! -s $d/calls && -e $d/c.school-ubuntu && -e $d/home/distrobox-bin/tkgate && -e $d/home/.cache/school-distrobox/state/tkgate.installing && -L $d/home/.cache/school-distrobox/state/lock && $(cat "$d/home/.cache/school-distrobox/state/setup.pid") == "$p" ]] && kill -0 "$p" 2>/dev/null && out_has "stop it before clearing" "$d/out"; then pass
  else fail "$h: clear during setup" "rc=$(cat "$d/rc"); $(tail -3 "$d/out" | tr '\n' ' ')"; fi
  kill_live "$d"

  SETUP_PRE='pre_clear_full; pre_lock_dead'
  run_clear_scenario lockdead
  d="$WORK/$h.clear.lockdead"
  printf "  %-70s " "control: clear after the holder died (flock free) clears normally, exit 0"
  if [[ $(cat "$d/rc") -eq 0 && $(ncalls "rm school-ubuntu" "$d") -eq 1 ]] && out_has "Removed:" "$d/out"; then pass
  else fail "$h: clear dead holder" "rc=$(cat "$d/rc"); $(tail -3 "$d/out" | tr '\n' ' ')"; fi

  SETUP_PRE='pre_lock_unopenable'
  run_clear_scenario lockopen
  d="$WORK/$h.clear.lockopen"
  printf "  %-70s " "clear, setup.lock cannot be opened (a directory): exit 1, 'cannot open', no call"
  if [[ $(cat "$d/rc") -eq 1 && ! -s $d/calls ]] && out_has "cannot open" "$d/out"; then pass
  else fail "$h: clear unopenable lock" "rc=$(cat "$d/rc"); $(tail -3 "$d/out" | tr '\n' ' ')"; fi

  SETUP_PRE=""
  run_clear_scenario nothing
  d="$WORK/$h.clear.nothing"
  printf "  %-70s " "clear on a clean HOME: exit 0, prints Nothing to clear, no Removed line, no call"
  if [[ $(cat "$d/rc") -eq 0 && ! -s $d/calls ]] && out_has "Nothing to clear" "$d/out" && out_lacks "Removed:" "$d/out"; then pass
  else fail "$h: clear nothing" "rc=$(cat "$d/rc"); $(tail -3 "$d/out" | tr '\n' ' ')"; fi

  SETUP_PRE='mkdir -p "$d/home/.cache/school-distrobox/state"; : >"$d/home/.cache/school-distrobox/state/setup.lock"; echo 4242 >"$d/home/.cache/school-distrobox/state/setup.pid"'
  run_clear_scenario kept
  d="$WORK/$h.clear.kept"
  printf "  %-70s " "clear after a finished setup (only setup.lock and setup.pid in the state dir): Nothing to clear, both files kept"
  if [[ $(cat "$d/rc") -eq 0 ]] && out_has "Nothing to clear" "$d/out" && [[ -f $d/home/.cache/school-distrobox/state/setup.lock && $(cat "$d/home/.cache/school-distrobox/state/setup.pid") == 4242 ]]; then pass
  else fail "$h: clear kept files" "rc=$(cat "$d/rc"); $(tail -3 "$d/out" | tr '\n' ' ')"; fi
  SETUP_PRE=""
}

stub_run_setup() {
  local rpm_dir gen rpm d dA dB dC dE staged stagedir
  d="$WORK/$h.stubcase"
  mkdir -p "$d"
  gen="$d/General Space"
  rpm_dir="$gen/software/oracle-sql-developer"
  rpm="$rpm_dir/sqldeveloper-1.2.3.noarch.rpm"
  mkdir -p "$rpm_dir"
  printf 'rpm-bytes' >"$rpm"
  mkdir -p "$d/plain"

  run_setup_scenario mounted "$gen" ext4
  dA="$WORK/$h.stub.mounted"
  stagedir="$dA/home/.cache/school-distrobox"
  staged="$stagedir/sqldeveloper-1.2.3.noarch.rpm"
  printf "  %-70s " "setup script: no distrobox/podman store path left after stubbing"
  if file_lacks 'bin/(distrobox|podman)' "$dA/setup.sh" && out_has "$WORK/$h.resolve.sh" "$dA/setup.sh" && out_has "$WORK/$h.stage.sh" "$dA/setup.sh"; then pass
  else fail "$h: stub substitution" "a real distrobox/podman path remains or the resolver/stage call was not rewritten"; fi
  printf "  %-70s " "setup script stub-run exits 0 and provisions both containers"
  if [[ $(cat "$dA/rc") -eq 0 && -e $dA/c.school-ubuntu && -e $dA/c.school-arch ]]; then pass; else fail "$h: setup stub-run" "rc=$(cat "$dA/rc"); $(tail -3 "$dA/out" | tr '\n' ' ')"; fi
  log_stats "$dA/log" "$staged" "$rpm"
  printf "  %-70s " "every distrobox enter/podman exec command is exactly one argument"
  if [[ $N -ge 7 && $BAD -eq 0 ]]; then pass; else fail "$h: argument counts" "$BAD of $N invocations have a wrong argument count"; fi
  printf "  %-70s " "sqldeveloper postInstall (sed + grep) is ONE container argument"
  if [[ $FOUND -eq 1 ]]; then pass; else fail "$h: postInstall quoting" "no single-argument invocation holds both the sed and the grep line"; fi
  printf "  %-70s " "STAGED copy (a plain file under ~/.cache/school-distrobox) reaches the container install as one extra argument, once"
  if [[ $RPMSEEN -eq 1 ]]; then pass; else fail "$h: RPM argument" "install invocations carrying the staged path as the last of two extra arguments: $RPMSEEN"; fi
  printf "  %-70s " "the davfs/OpenCloud original path is never passed to a container command"
  if [[ $ORIGSEEN -eq 0 ]]; then pass; else fail "$h: original path in container" "$ORIGSEEN container commands got the OpenCloud path $rpm"; fi
  printf "  %-70s " "the container sees a readable staged file with the original content at install time"
  if [[ -f $dA/rpm-seen && $(cat "$dA/rpm-seen") == rpm-bytes ]]; then pass; else fail "$h: staged content" "staged file unreadable or different at install time: $(cat "$dA/rpm-seen" 2>&1)"; fi
  printf "  %-70s " "after a successful install the staged copy is KEPT (plain file, original content), the original is intact, no .part file"
  if [[ -f $staged && ! -L $staged && $(cat "$staged") == rpm-bytes && $(cat "$rpm") == rpm-bytes && -z $(parts_in "$stagedir") ]]; then pass
  else fail "$h: staged kept" "staged=$([[ -e $staged ]] && echo present || echo gone) original=$(cat "$rpm" 2>&1)"; fi

  setup_distrobox_checks "$gen" "$dA"
  interrupt_checks "$gen"

  SETUP_ENV=(SCHOOL_STAGE_MARGIN_BYTES=999999999999999999)
  run_setup_scenario stagefail "$gen" ext4
  SETUP_ENV=()
  dE="$WORK/$h.stub.stagefail"
  printf "  %-70s " "setup, staging fails (not enough space): exit 1, FAILED to stage line, no container install, nothing left staged"
  if [[ $(cat "$dE/rc") -eq 1 ]] && out_has "FAILED to stage the installer for oracle-sqldeveloper" "$dE/out" && out_has "not enough free space" "$dE/out" \
    && out_lacks "Cannot install" "$dE/out" && ! grep -q bsdtar <(log_scripts "$dE/log") && [[ ! -e $dE/rpm-seen ]] \
    && [[ -z $(staged_files "$dE") && $(cat "$rpm") == rpm-bytes ]]; then pass
  else fail "$h: setup stage failure" "rc=$(cat "$dE/rc"); $(tail -5 "$dE/out" | tr '\n' ' ')"; fi
  printf "  %-70s " "setup, staging fails: tkgate still installs, the failure is not reported as BLOCKED (exit 3)"
  if out_has "tkgate installed and verified" "$dE/out" && [[ $(cat "$dE/rc") -ne 3 ]]; then pass
  else fail "$h: setup stage failure scope" "tkgate missing or exit 3; $(tail -5 "$dE/out" | tr '\n' ' ')"; fi

  run_setup_scenario missing /proc ""
  dB="$WORK/$h.stub.missing"
  printf "  %-70s " "setup, General space mounted but RPM missing: exit 1, FAILED line, no container install, nothing staged"
  if [[ $(cat "$dB/rc") -eq 1 ]] && out_has "FAILED to install oracle-sqldeveloper" "$dB/out" && out_lacks "Cannot install" "$dB/out" && ! grep -q bsdtar <(log_scripts "$dB/log") && [[ -z $(staged_files "$dB") ]]; then pass
  else fail "$h: setup rpm missing" "rc=$(cat "$dB/rc"); $(tail -4 "$dB/out" | tr '\n' ' ')"; fi

  run_setup_scenario unmounted "$d/plain" ""
  dC="$WORK/$h.stub.unmounted"
  printf "  %-70s " "setup, OpenCloud not mounted: exit 3, blocked message, never FAILED or RPM missing"
  if [[ $(cat "$dC/rc") -eq 3 ]] \
    && out_has "Cannot install oracle-sqldeveloper: OpenCloud is not mounted, nothing was installed." "$dC/out" \
    && out_lacks "FAILED to install oracle-sqldeveloper" "$dC/out" && out_lacks "FAILED to stage" "$dC/out" && out_lacks "not found" "$dC/out" && out_lacks "upload it" "$dC/out"; then pass
  else fail "$h: setup not mounted" "rc=$(cat "$dC/rc"); $(tail -5 "$dC/out" | tr '\n' ' ')"; fi
  printf "  %-70s " "setup, OpenCloud not mounted: no container command for SQL Developer, nothing staged, no .installing marker, tkgate still installs"
  if ! grep -qE 'pacman|bsdtar' <(log_scripts "$dC/log") && out_has "tkgate installed and verified" "$dC/out" && [[ -z $(staged_files "$dC") && ! -e $dC/home/.cache/school-distrobox/state/oracle-sqldeveloper.installing ]]; then pass
  else fail "$h: setup not mounted containers" "a pacman/bsdtar command ran, something was staged, a marker stayed or tkgate did not install"; fi
}

resolver_checks() {
  local d gen rpm line dflt
  d="$WORK/$h.rcase"
  mkdir -p "$d/plain" "$d/General Space/software/oracle-sql-developer" "$d/empty"
  gen="$d/General Space"
  rpm="$gen/software/oracle-sql-developer/sqldeveloper-9.9.9.noarch.rpm"
  printf 'rpm-bytes' >"$rpm"

  line=$(grep -m1 'dir="${SCHOOL_OPENCLOUD_GENERAL_DIR:-' "$WORK/$h.resolve.sh")
  dflt=${line#*:-}
  dflt=${dflt%\}\"}
  dflt=${dflt//\$HOME/$(jq -r .home "$WORK/$h.drvs")}
  printf "  %-70s " "rpm-resolve: default directory is ~/opencloud/University/0001-General, a school davfs mount"
  if [[ $dflt == "$(jq -r .home "$WORK/$h.drvs")/opencloud/University/0001-General" ]] && jq -e --arg m "$dflt" '.mounts | index($m)' "$WORK/$h.drvs" >/dev/null; then pass
  else fail "$h: rpm-resolve default dir" "default '$dflt' is not the General mount among $(jq -c .mounts "$WORK/$h.drvs")"; fi
  printf "  %-70s " "rpm-resolve: RPM glob is software/oracle-sql-developer/sqldeveloper-*.noarch.rpm in that dir"
  if grep -qF '"$dir"/software/oracle-sql-developer/sqldeveloper-*.noarch.rpm' "$WORK/$h.resolve.sh"; then pass; else fail "$h: rpm-resolve glob" "glob line missing"; fi

  run_resolve "$d/plain"
  printf "  %-70s " "rpm-resolve: plain (not mounted) directory exits 10, no stdout, no RPM-missing text"
  if [[ $RESOLVE_RC -eq 10 && -z $RESOLVE_OUT && $RESOLVE_ERR == *"not mounted"* && $RESOLVE_ERR != *"not found"* && $RESOLVE_ERR != *"upload"* ]]; then pass
  else fail "$h: rpm-resolve 10" "rc=$RESOLVE_RC out='$RESOLVE_OUT' err='$RESOLVE_ERR'"; fi
  run_resolve /proc
  printf "  %-70s " "rpm-resolve: mounted directory without the RPM exits 11 with the upload hint"
  if [[ $RESOLVE_RC -eq 11 && -z $RESOLVE_OUT && $RESOLVE_ERR == *"not found"* && $RESOLVE_ERR == *"upload it"* ]]; then pass
  else fail "$h: rpm-resolve 11" "rc=$RESOLVE_RC out='$RESOLVE_OUT' err='$RESOLVE_ERR'"; fi
  run_resolve "$gen" ext4
  printf "  %-70s " "rpm-resolve: mounted directory with the RPM exits 0 and prints the exact path"
  if [[ $RESOLVE_RC -eq 0 && $RESOLVE_OUT == "$rpm" ]]; then pass; else fail "$h: rpm-resolve 0" "rc=$RESOLVE_RC out='$RESOLVE_OUT'"; fi
  run_resolve "$gen" autofs
  printf "  %-70s " "control: rpm-resolve treats an autofs-only mount as not mounted (exit 10 although the RPM exists)"
  if [[ $RESOLVE_RC -eq 10 && -z $RESOLVE_OUT ]]; then pass; else fail "$h: rpm-resolve autofs" "rc=$RESOLVE_RC out='$RESOLVE_OUT'"; fi
  run_resolve "$d/empty" ext4
  printf "  %-70s " "control: rpm-resolve exits 11, not 10, when a mounted directory merely lacks the RPM"
  if [[ $RESOLVE_RC -eq 11 ]]; then pass; else fail "$h: rpm-resolve mounted empty" "rc=$RESOLVE_RC"; fi

  mkdir -p "$d/zero/software/oracle-sql-developer" "$d/multi/software/oracle-sql-developer" "$d/cache1" "$d/cache2" "$d/cache3"
  : >"$d/zero/software/oracle-sql-developer/sqldeveloper-1.0.0.noarch.rpm"
  run_resolve "$d/zero" ext4
  printf "  %-70s " "control: rpm-resolve ignores a 0-byte RPM on OpenCloud (exit 11, nothing printed)"
  if [[ $RESOLVE_RC -eq 11 && -z $RESOLVE_OUT ]]; then pass; else fail "$h: rpm-resolve empty rpm" "rc=$RESOLVE_RC out='$RESOLVE_OUT'"; fi

  local v
  for v in 9.9.9 10.1.0 9.10.0; do printf 'rpm-bytes' >"$d/multi/software/oracle-sql-developer/sqldeveloper-$v.noarch.rpm"; done
  run_resolve "$d/multi" ext4
  printf "  %-70s " "rpm-resolve: several RPMs on OpenCloud, the highest VERSION wins (10.1.0 over 9.10.0 and 9.9.9)"
  if [[ $RESOLVE_RC -eq 0 && $RESOLVE_OUT == "$d/multi/software/oracle-sql-developer/sqldeveloper-10.1.0.noarch.rpm" ]]; then pass; else fail "$h: rpm-resolve highest" "rc=$RESOLVE_RC out='$RESOLVE_OUT'"; fi
  printf "  %-70s " "control: a plain lexical sort of the same names would pick 9.9.9 (the data tells version sort from string sort)"
  if [[ $(printf '%s\n' sqldeveloper-9.9.9 sqldeveloper-10.1.0 sqldeveloper-9.10.0 | LC_ALL=C sort | tail -n 1) == sqldeveloper-9.9.9 ]]; then pass; else fail "$h: resolver sort control" "lexical sort no longer differs from version sort"; fi

  for v in 2.0.0 10.0.0; do printf 'rpm-bytes' >"$d/cache1/sqldeveloper-$v.noarch.rpm"; done
  RESOLVE_STAGE="$d/cache1"
  run_resolve "$d/plain"
  printf "  %-70s " "rpm-resolve: the kept staged copies win over OpenCloud even when it is unmounted; highest version first (10.0.0 over 2.0.0)"
  if [[ $RESOLVE_RC -eq 0 && $RESOLVE_OUT == "$d/cache1/sqldeveloper-10.0.0.noarch.rpm" ]]; then pass; else fail "$h: rpm-resolve cache" "rc=$RESOLVE_RC out='$RESOLVE_OUT' err='$RESOLVE_ERR'"; fi
  printf 'rpm-bytes' >"$d/cache2/sqldeveloper-1.0.0.noarch.rpm"
  RESOLVE_STAGE="$d/cache2"
  run_resolve "$gen" ext4
  printf "  %-70s " "rpm-resolve: a staged copy is preferred over a (newer) RPM on a mounted OpenCloud"
  if [[ $RESOLVE_RC -eq 0 && $RESOLVE_OUT == "$d/cache2/sqldeveloper-1.0.0.noarch.rpm" ]]; then pass; else fail "$h: rpm-resolve cache first" "rc=$RESOLVE_RC out='$RESOLVE_OUT'"; fi
  : >"$d/cache3/sqldeveloper-5.0.0.noarch.rpm"
  RESOLVE_STAGE="$d/cache3"
  run_resolve "$d/plain"
  printf "  %-70s " "control: a 0-byte staged copy is ignored (falls through to the not-mounted exit 10)"
  if [[ $RESOLVE_RC -eq 10 && -z $RESOLVE_OUT ]]; then pass; else fail "$h: rpm-resolve empty cache" "rc=$RESOLVE_RC out='$RESOLVE_OUT'"; fi
  RESOLVE_STAGE=""
}

run_deep() {
  local tag=$1 have=$2 enter_rc=$3 gen=$4 fs=$5 d="$WORK/$h.deep.$1"
  mkdir -p "$d/bin"
  [[ -n $fs ]] && make_findmnt_stub "$d/bin" "$fs"
  rewrite_stubs "$DEEP_TEXT" "$d/deep.sh" "$WORK/$h.resolve.sh" "$WORK/$h.stage.sh"
  STUB_HAVE=$have STUB_ENTER_RC=$enter_rc PATH="$d/bin:$PATH" HOME="$d" SCHOOL_OPENCLOUD_GENERAL_DIR="$gen" SCHOOL_RPM_MOUNT_TRIES=1 SCHOOL_RPM_MOUNT_SLEEP=0 \
    bash -c 'source "$1"; source "$2"' _ "$WORK/deep-stubs.sh" "$d/deep.sh" >"$d/out" 2>&1
  echo $? >"$d/rc"
}

deep_pre() {
  local st="$WORK/$h.deep.$1/.cache/school-distrobox/state"
  mkdir -p "$st"
  : >"$st/tkgate.installing"
  echo "$2" >"$st/setup.pid"
}

deep_pid_checks() {
  local d=$1 o pid st="$WORK/$h.deep.pidlive/.cache/school-distrobox/state"
  mkdir -p "$st"
  mkfifo "$WORK/$h.deep.fifo"
  (exec -a school-distrobox-setup bash -c 'exec 9>>"$1" && flock -n 9 && read -r -t 120 _ <>"$2"' _ "$st/setup.lock" "$WORK/$h.deep.fifo") &
  pid=$!
  wait_cmdline "$pid" school-distrobox-setup
  wait_locked "$st/setup.lock"
  deep_pre pidlive "$pid"
  run_deep pidlive 1 0 "$d/plain" ""
  o="$WORK/$h.deep.pidlive"
  printf "  %-70s " "deep check, setup.pid is a live school-distrobox-setup: reports it is running, ignores the markers"
  if out_has "school-distrobox-setup is running" "$o/out" && out_lacks "setup did not finish" "$o/out"; then pass
  else fail "$h: deep running setup" "rc=$(cat "$o/rc"); $(tail -4 "$o/out" | tr '\n' ' ')"; fi
  kill "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  (exec -a school-distrobox-setup bash -c 'read -r -t 120 _ <>"$1"' _ "$WORK/$h.deep.fifo") &
  pid=$!
  wait_cmdline "$pid" school-distrobox-setup
  deep_pre pidnolock "$pid"
  run_deep pidnolock 1 0 "$d/plain" ""
  o="$WORK/$h.deep.pidnolock"
  printf "  %-70s " "control: a live setup-named process without setup.lock on fd 9 is not a running setup"
  if [[ $(cat "$o/rc") -eq 1 ]] && out_lacks "is running" "$o/out" && out_has "tkgate.installing(setup did not finish)" "$o/out"; then pass
  else fail "$h: deep pid without lock" "rc=$(cat "$o/rc"); $(tail -4 "$o/out" | tr '\n' ' ')"; fi
  kill "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  deep_pre piddead "$pid"
  run_deep piddead 1 0 "$d/plain" ""
  o="$WORK/$h.deep.piddead"
  printf "  %-70s " "control: setup.pid of a dead process: not running, the leftover marker is reported (exit 1)"
  if [[ $(cat "$o/rc") -eq 1 ]] && out_lacks "is running" "$o/out" && out_has "tkgate.installing(setup did not finish)" "$o/out"; then pass
  else fail "$h: deep dead pid" "rc=$(cat "$o/rc"); $(tail -4 "$o/out" | tr '\n' ' ')"; fi
  sleep 120 &
  pid=$!
  deep_pre pidforeign "$pid"
  run_deep pidforeign 1 0 "$d/plain" ""
  o="$WORK/$h.deep.pidforeign"
  printf "  %-70s " "control: setup.pid of a live process that is not a setup run: not running, marker reported (pid reuse is not trusted)"
  if [[ $(cat "$o/rc") -eq 1 ]] && out_lacks "is running" "$o/out" && out_has "tkgate.installing(setup did not finish)" "$o/out"; then pass
  else fail "$h: deep foreign pid" "rc=$(cat "$o/rc"); $(tail -4 "$o/out" | tr '\n' ' ')"; fi
  kill "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  return 0
}

deep_checks() {
  local d="$WORK/$h.rcase" o
  run_deep nocontainer 0 1 "$d/plain" ""
  o="$WORK/$h.deep.nocontainer"
  printf "  %-70s " "deep check, not mounted: exit 1, cannot verify the RPM, never RPM missing"
  if [[ $(cat "$o/rc") -eq 1 ]] && out_has "oracle-sqldeveloper: cannot verify the RPM: opencloud not mounted" "$o/out" && out_lacks "not found" "$o/out" && out_lacks "upload it" "$o/out"; then pass
  else fail "$h: deep not mounted" "rc=$(cat "$o/rc"); $(tail -5 "$o/out" | tr '\n' ' ')"; fi
  run_deep notinstalled 1 1 "$d/plain" ""
  o="$WORK/$h.deep.notinstalled"
  printf "  %-70s " "deep check, container present but tool missing, not mounted: same verdict"
  if [[ $(cat "$o/rc") -eq 1 ]] && out_has "cannot verify the RPM: opencloud not mounted" "$o/out" && out_lacks "upload it" "$o/out"; then pass
  else fail "$h: deep not installed" "rc=$(cat "$o/rc"); $(tail -5 "$o/out" | tr '\n' ' ')"; fi
  run_deep rpmmissing 0 1 /proc ""
  o="$WORK/$h.deep.rpmmissing"
  printf "  %-70s " "deep check, mounted without RPM: exit 1, upload hint, no cannot-verify message"
  if [[ $(cat "$o/rc") -eq 1 ]] && out_has "upload it" "$o/out" && out_lacks "cannot verify" "$o/out"; then pass
  else fail "$h: deep rpm missing" "rc=$(cat "$o/rc"); $(tail -5 "$o/out" | tr '\n' ' ')"; fi
  deep_pid_checks "$d"
  run_deep installed 1 0 "$d/plain" ""
  o="$WORK/$h.deep.installed"
  printf "  %-70s " "deep check, everything installed: exit 0 and the resolver is not run"
  if [[ $(cat "$o/rc") -eq 0 ]] && out_has "All distrobox tools are present and verified." "$o/out" && out_lacks "not mounted" "$o/out" && out_lacks "cannot verify" "$o/out"; then pass
  else fail "$h: deep installed" "rc=$(cat "$o/rc"); $(tail -5 "$o/out" | tr '\n' ' ')"; fi
}

tree_sum() { (cd "$1" && find . -mindepth 1 | LC_ALL=C sort | xargs -d '\n' -r cksum 2>/dev/null | cksum); }

sync_checks() {
  local d="$WORK/$h.sync.run" s
  rm -rf "$d"
  mkdir -p "$d/src/.claude/skills" "$d/src/.claude/commands" "$d/dst/.claude/skills" "$d/dst/.claude/agents" "$d/dst/.claude/other" "$d/dst1" "$d/dst3/.claude/skills"
  echo a >"$d/src/.claude/skills/a.md"
  echo c >"$d/src/.claude/commands/c.md"
  echo mcp >"$d/src/.mcp.json"
  echo stale >"$d/dst/.claude/skills/stale.md"
  echo keep >"$d/dst/.claude/agents/keep.md"
  echo keep >"$d/dst/.claude/other/keep.md"
  echo keep >"$d/dst/keepme.txt"
  echo old >"$d/dst/.mcp.json"
  echo keep >"$d/dst1/sentinel"
  echo stale >"$d/dst3/.claude/skills/stale.md"
  sed -E -e 's#^src=.*#src="$TEST_SRC"#' -e 's#^dst=.*#dst="$TEST_DST"#' -e 's# -o [^ ]+ -g [^ ]+##' -e 's# --chown=[^ ]+##' "$WORK/$h.sync" >"$d/sync.sh"
  sed 's# --delete##' "$d/sync.sh" >"$d/sync-nodelete.sh"
  printf "  %-70s " "school-claude-sync: rewritten test copy points at temp dirs, no chown left"
  if grep -qF 'TEST_SRC' "$d/sync.sh" && grep -qF 'TEST_DST' "$d/sync.sh" && file_lacks 'chown| -o ' "$d/sync.sh"; then pass; else fail "$h: sync rewrite" "sed did not rewrite the sync script"; fi
  syntax_check "$h" "school-claude-sync (service script)" "$WORK/$h.sync"

  TEST_SRC="$d/none" TEST_DST="$d/dst1" bash "$d/sync.sh" >"$d/out1" 2>&1
  s=$?
  printf "  %-70s " "school-claude-sync: missing source exits 0 and leaves the destination untouched"
  if [[ $s -eq 0 && $(ls -A "$d/dst1") == sentinel && $(cat "$d/dst1/sentinel") == keep ]] && out_has "nothing to copy" "$d/out1"; then pass
  else fail "$h: sync missing source" "rc=$s; $(cat "$d/out1")"; fi

  local before
  before=$(tree_sum "$d/src")
  TEST_SRC="$d/src" TEST_DST="$d/dst" bash "$d/sync.sh" >"$d/out2" 2>&1
  s=$?
  printf "  %-70s " "school-claude-sync: mirrors skills and commands, copies .mcp.json, source unchanged"
  if [[ $s -eq 0 && $(cat "$d/dst/.claude/skills/a.md") == a && $(cat "$d/dst/.claude/commands/c.md") == c && $(cat "$d/dst/.mcp.json") == mcp && $(tree_sum "$d/src") == "$before" ]]; then pass
  else fail "$h: sync copy" "rc=$s; $(cat "$d/out2")"; fi
  printf "  %-70s " "school-claude-sync: --delete removes stale files only inside a mirrored managed dir"
  if [[ ! -e $d/dst/.claude/skills/stale.md ]]; then pass; else fail "$h: sync delete" "stale file survived inside .claude/skills"; fi
  printf "  %-70s " "school-claude-sync: other dirs, an absent-in-source managed dir and loose files are kept"
  if [[ -e $d/dst/.claude/other/keep.md && -e $d/dst/.claude/agents/keep.md && -e $d/dst/keepme.txt ]]; then pass
  else fail "$h: sync scope" "a file outside the mirrored dirs was deleted"; fi
  TEST_SRC="$d/src" TEST_DST="$d/dst3" bash "$d/sync-nodelete.sh" >"$d/out3" 2>&1
  printf "  %-70s " "control: the same script without --delete keeps the stale file (the delete check can fail)"
  if [[ -e $d/dst3/.claude/skills/stale.md ]]; then pass; else fail "$h: sync control" "stale file vanished without --delete"; fi
}

same_helper_shape_check() {
  norm() { sed -e "s#school-$1-sync#@NAME@#g" -e "s#^dir=.*#dir=@DIR@#" -e "s#https://[^ ]*#@URL@#" -e "s#\(--branch\|origin\) [A-Za-z0-9._/-]*#\1 @BRANCH@#" "$2"; }
  local a b ctl
  a=$(norm dotfiles "$WORK/$h.dotfilessync.script"); b=$(norm nix "$WORK/$h.nixsync.script")
  printf "  %-70s " "school-dotfiles-sync and school-nix-sync share one helper shape (script identical modulo name, dir, url, branch)"
  if [[ -n $a && $a == "$b" ]]; then pass; else fail "$h: sync shape" "scripts differ beyond name/dir/url/branch"; fi
  ctl=$(norm nix "$WORK/$h.nixsync.script" | sed 's/--depth 1/--depth 2/')
  printf "  %-70s " "control: the shape comparison rejects a script with a changed clone depth"
  if [[ $a != "$ctl" ]]; then pass; else fail "$h: sync shape control" "normalised diff ignores structural changes"; fi
}

repo_sync_checks() {
  local u="$1" key="$2" fd="$3" want_url="$4" want_branch="$5"
  local d="$WORK/$h.$u.run" s f verbs
  rm -rf "$d"
  mkdir -p "$d/bin" "$d/home1/$fd/.git" "$d/home2" "$d/home3/$fd" "$d/home4" "$d/home5/$fd/.git"
  echo keep >"$d/home1/$fd/marker"
  echo keep >"$d/home3/$fd/marker"
  echo keep >"$d/home5/$fd/marker"
  drv_text "$(jq -r ".$key[0]" "$WORK/$h.drvs")" | unstore_bin >"$d/sync.sh"
  cat >"$d/bin/git" <<'GIT'
#!/bin/sh
echo "$*" >>"$GIT_LOG"
[ -z "${GIT_FAIL:-}" ] || exit 1
[ "$1" = clone ] || exit 0
for last; do :; done
mkdir -p "$last/.git"
GIT
  chmod +x "$d/bin/git"
  f="$d/sync.sh"
  syntax_check "$h" "$u (user unit script)" "$f"
  cp "$f" "$WORK/$h.$key.script"
  verbs=$(grep -E '^[[:space:]]*git ' "$f" | sed -E 's/^[[:space:]]*git( -C "\$dir")? ([a-z]+).*/\2/' | sort -u | tr '\n' ' ')
  printf "  %-70s " "$u: shallow clone of the expected public https URL and branch, no ssh/private URL or credentials"
  if grep -qF "git clone --quiet --depth 1 --branch $want_branch $want_url " "$f" && grep -qE 'git clone .* https://[A-Za-z0-9./_-]+ ' "$f" && file_lacks 'git@|ssh://|dotfiles-private|://[^ /]*@' "$f"; then pass
  else fail "$h: $u url" "clone line is not a plain public https clone, or a private/ssh URL appears"; fi
  printf "  %-70s " "$u: only git clone, fetch and reset; fetch and reset target origin and FETCH_HEAD"
  if [[ $verbs == "clone fetch reset " ]] && grep -qF "git -C \"\$dir\" fetch --quiet --depth 1 origin $want_branch" "$f" && grep -qF 'reset --quiet --hard FETCH_HEAD' "$f"; then pass
  else fail "$h: $u verbs" "git verbs: $verbs"; fi
  printf "  %-70s " "$u: the clone branch equals the fetched branch and the expected one; target is \$HOME/<dir>"
  if [[ $(grep -oE -- '--branch [A-Za-z0-9._/-]+' "$f") == "--branch $want_branch" && $(grep -oE -- '--branch [A-Za-z0-9._/-]+' "$f") == "--branch $(grep -oE 'origin [A-Za-z0-9._/-]+$' "$f" | cut -d' ' -f2)" ]] && grep -qF "dir=\"\$HOME/$fd\"" "$f"; then pass
  else fail "$h: $u branch/target" "branch or target differs"; fi
  printf "  %-70s " "$u: mv is guarded; rm only touches the temp dir; non-git dir exits 1"
  if grep -qF '[ -e "$dir" ] || mv' "$f" && grep -qE 'rm -rf "\$tmp"' "$f" && ! grep -E '(^|[^a-z])rm ' "$f" | grep -vqF '"$tmp"' && grep -qE '^[[:space:]]*exit 1$' "$f"; then pass
  else fail "$h: $u guards" "guard, rm scope or non-git exit differs"; fi

  : >"$d/log1"
  PATH="$d/bin:$PATH" HOME="$d/home1" GIT_LOG="$d/log1" bash "$f" >"$d/out1" 2>&1
  s=$?
  printf "  %-70s " "$u: an existing checkout is fetched and hard-reset, never cloned"
  if [[ $s -eq 0 && $(grep -c ' fetch ' "$d/log1") -eq 1 && $(grep -c ' reset ' "$d/log1") -eq 1 && $(grep -c 'clone' "$d/log1") -eq 0 && $(cat "$d/home1/$fd/marker") == keep && $(ls -A "$d/home1") == "$fd" ]]; then pass
  else fail "$h: $u existing" "rc=$s; git log: $(cat "$d/log1"); home: $(ls -A "$d/home1" | tr '\n' ' ')"; fi

  : >"$d/log2"
  PATH="$d/bin:$PATH" HOME="$d/home2" GIT_LOG="$d/log2" bash "$f" >"$d/out2" 2>&1
  s=$?
  printf "  %-70s " "$u: a missing ~/<dir> is cloned once, no temp dir left behind"
  if [[ $s -eq 0 && -d $d/home2/$fd/.git && $(wc -l <"$d/log2") -eq 1 && $(grep -cE "^clone .* $d/home2/\.$u\.[^/]+/repo\$" "$d/log2") -eq 1 && $(ls -A "$d/home2") == "$fd" ]]; then pass
  else fail "$h: $u missing" "rc=$s; git log: $(cat "$d/log2"); home: $(ls -A "$d/home2" | tr '\n' ' ')"; fi

  : >"$d/log3"
  PATH="$d/bin:$PATH" HOME="$d/home3" GIT_LOG="$d/log3" bash "$f" >"$d/out3" 2>&1
  s=$?
  printf "  %-70s " "$u: a non-git ~/<dir> exits 1, is untouched and git is not called"
  if [[ $s -eq 1 && ! -s $d/log3 && $(cat "$d/home3/$fd/marker") == keep && $(ls -A "$d/home3/$fd") == marker && $(ls -A "$d/home3") == "$fd" ]]; then pass
  else fail "$h: $u non-git" "rc=$s; git log: $(cat "$d/log3"); home: $(ls -A "$d/home3" | tr '\n' ' ')"; fi

  : >"$d/log4"
  PATH="$d/bin:$PATH" HOME="$d/home4" GIT_LOG="$d/log4" GIT_FAIL=1 bash "$f" >"$d/out4" 2>&1
  s=$?
  printf "  %-70s " "control: a failing clone leaves no ~/<dir> and no temp dir and exits non-zero"
  if [[ $s -ne 0 && -z $(ls -A "$d/home4") && -s $d/log4 ]]; then pass
  else fail "$h: $u clone failure" "rc=$s; home: $(ls -A "$d/home4" | tr '\n' ' ')"; fi

  : >"$d/log5"
  PATH="$d/bin:$PATH" HOME="$d/home5" GIT_LOG="$d/log5" GIT_FAIL=1 bash "$f" >"$d/out5" 2>&1
  s=$?
  printf "  %-70s " "control: a failing fetch exits non-zero and keeps the existing checkout"
  if [[ $s -ne 0 && -s $d/log5 && $(cat "$d/home5/$fd/marker") == keep && -d $d/home5/$fd/.git && $(ls -A "$d/home5") == "$fd" ]]; then pass
  else fail "$h: $u fetch failure" "rc=$s; home: $(ls -A "$d/home5" | tr '\n' ' ')"; fi
}

run_stage() {
  local src=$1 dir=$2 d="$WORK/$h.stagecase"
  shift 2
  STAGE_OUT=$(env SCHOOL_STAGE_DIR="$dir" "$@" bash "$WORK/$h.stage.sh" "$src" 2>"$d/err")
  STAGE_RC=$?
  STAGE_ERR=$(cat "$d/err")
}

parts_in() { find "$1" -name '*.part*' 2>/dev/null | head -n1; }

stage_checks() {
  local d="$WORK/$h.stagecase" src dest pid i rc9
  rm -rf "$d"
  mkdir -p "$d/General Space" "$d/bin-fail" "$d/bin-short" "$d/bin-slow"
  src="$d/General Space/sqldeveloper-1.2.3.noarch.rpm"
  printf 'rpm-bytes' >"$src"

  printf "  %-70s " "stage: the copy passes the source and the temp name quoted after --"
  if grep -qF -- 'cp -- "$src" "$tmp"' "$WORK/$h.stage.sh"; then pass; else fail "$h: stage copy form" "cp arguments not quoted or not after --"; fi

  dest="$d/s1/sqldeveloper-1.2.3.noarch.rpm"
  run_stage "$src" "$d/s1"
  printf "  %-70s " "stage: copies to <dir>/<basename>, prints exactly that path, leaves no temp file and the source intact"
  if [[ $STAGE_RC -eq 0 && $STAGE_OUT == "$dest" && $(cat "$dest") == rpm-bytes && $(ls -A "$d/s1") == "sqldeveloper-1.2.3.noarch.rpm" && $(cat "$src") == rpm-bytes && $STAGE_ERR == *Staging* ]]; then pass
  else fail "$h: stage copy" "rc=$STAGE_RC out='$STAGE_OUT' dir: $(ls -A "$d/s1" 2>&1 | tr '\n' ' ') err='$STAGE_ERR'"; fi

  mkdir -p "$d/s2"
  printf 'XXXXXXXXX' >"$d/s2/sqldeveloper-1.2.3.noarch.rpm"
  run_stage "$src" "$d/s2"
  printf "  %-70s " "stage: an existing copy of the same size is reused (not rewritten, no copy message)"
  if [[ $STAGE_RC -eq 0 && $STAGE_OUT == "$d/s2/sqldeveloper-1.2.3.noarch.rpm" && $(cat "$d/s2/sqldeveloper-1.2.3.noarch.rpm") == XXXXXXXXX && $STAGE_ERR != *Staging* ]]; then pass
  else fail "$h: stage reuse" "rc=$STAGE_RC content=$(cat "$d/s2/sqldeveloper-1.2.3.noarch.rpm") err='$STAGE_ERR'"; fi

  mkdir -p "$d/s3"
  printf 'short' >"$d/s3/sqldeveloper-1.2.3.noarch.rpm"
  run_stage "$src" "$d/s3"
  printf "  %-70s " "control: an existing copy of another size is replaced by a fresh copy"
  if [[ $STAGE_RC -eq 0 && $(cat "$d/s3/sqldeveloper-1.2.3.noarch.rpm") == rpm-bytes && -z $(parts_in "$d/s3") ]]; then pass
  else fail "$h: stage replace" "rc=$STAGE_RC content=$(cat "$d/s3/sqldeveloper-1.2.3.noarch.rpm")"; fi

  run_stage "$src" "$d/s4" SCHOOL_STAGE_MARGIN_BYTES=999999999999999999
  printf "  %-70s " "stage: not enough free space (size + margin) exits 1 with a clear message, no stdout, no copy, no temp file"
  if [[ $STAGE_RC -eq 1 && -z $STAGE_OUT && $STAGE_ERR == *"not enough free space"* && ! -e $d/s4/sqldeveloper-1.2.3.noarch.rpm && -z $(parts_in "$d/s4") ]]; then pass
  else fail "$h: stage no space" "rc=$STAGE_RC out='$STAGE_OUT' err='$STAGE_ERR'"; fi
  run_stage "$src" "$d/s4b" SCHOOL_STAGE_MARGIN_BYTES=0
  printf "  %-70s " "control: the same file stages fine with a zero margin (only the margin made the previous case fail)"
  if [[ $STAGE_RC -eq 0 && -f $d/s4b/sqldeveloper-1.2.3.noarch.rpm ]]; then pass; else fail "$h: stage margin control" "rc=$STAGE_RC err='$STAGE_ERR'"; fi

  printf '#!/bin/sh\nfor last; do :; done\nprintf part >"$last"\nexit 1\n' >"$d/bin-fail/cp"
  printf '#!/bin/sh\nfor last; do :; done\nprintf rpm >"$last"\nexit 0\n' >"$d/bin-short/cp"
  chmod +x "$d/bin-fail/cp" "$d/bin-short/cp"
  run_stage "$src" "$d/s5" PATH="$d/bin-fail:$PATH"
  printf "  %-70s " "stage: a failing cp exits 1 with a clear message, leaves no destination and the temp file is removed"
  if [[ $STAGE_RC -eq 1 && -z $STAGE_OUT && $STAGE_ERR == *"copy of"*"failed"* && ! -e $d/s5/sqldeveloper-1.2.3.noarch.rpm && -z $(parts_in "$d/s5") ]]; then pass
  else fail "$h: stage cp failure" "rc=$STAGE_RC out='$STAGE_OUT' err='$STAGE_ERR' left: $(ls -A "$d/s5" 2>&1 | tr '\n' ' ')"; fi
  run_stage "$src" "$d/s6" PATH="$d/bin-short:$PATH"
  printf "  %-70s " "stage: a truncated copy (cp exits 0, wrong size) is rejected, never renamed into place, temp file removed"
  if [[ $STAGE_RC -eq 1 && -z $STAGE_OUT && $STAGE_ERR == *"incomplete copy"* && ! -e $d/s6/sqldeveloper-1.2.3.noarch.rpm && -z $(parts_in "$d/s6") ]]; then pass
  else fail "$h: stage short copy" "rc=$STAGE_RC out='$STAGE_OUT' err='$STAGE_ERR' left: $(ls -A "$d/s6" 2>&1 | tr '\n' ' ')"; fi

  run_stage "$d/General Space/none.rpm" "$d/s7"
  printf "  %-70s " "stage: a missing source exits 1 before anything is created"
  if [[ $STAGE_RC -eq 1 && -z $STAGE_OUT && $STAGE_ERR == *"not a readable file"* && ! -e $d/s7 ]]; then pass
  else fail "$h: stage missing source" "rc=$STAGE_RC err='$STAGE_ERR'"; fi
  run_stage "" "$d/s7"
  printf "  %-70s " "stage: an empty source argument exits 1"
  if [[ $STAGE_RC -eq 1 && -z $STAGE_OUT && ! -e $d/s7 ]]; then pass; else fail "$h: stage empty arg" "rc=$STAGE_RC"; fi

  : >"$d/empty.rpm"
  run_stage "$d/empty.rpm" "$d/s7b"
  printf "  %-70s " "stage: a 0-byte source is rejected (exit 1, 'is empty'), nothing staged"
  if [[ $STAGE_RC -eq 1 && -z $STAGE_OUT && $STAGE_ERR == *"is empty"* && -z $(find "$d/s7b" -type f 2>/dev/null) ]]; then pass
  else fail "$h: stage empty source" "rc=$STAGE_RC err='$STAGE_ERR'"; fi
  mkdir -p "$d/s7c"
  : >"$d/s7c/.sqldeveloper-1.2.3.noarch.rpm.part.4242"
  run_stage "$src" "$d/s7c"
  printf "  %-70s " "stage: an orphan .part file of a SIGKILLed earlier run is removed at start, the new copy is staged"
  if [[ $STAGE_RC -eq 0 && -z $(parts_in "$d/s7c") && $(cat "$d/s7c/sqldeveloper-1.2.3.noarch.rpm") == rpm-bytes ]]; then pass
  else fail "$h: stage orphan part" "rc=$STAGE_RC left: $(ls -A "$d/s7c" | tr '\n' ' ')"; fi

  mkdir -p "$d/s8"
  printf 'victim-xx' >"$d/victim"
  ln -s "$d/victim" "$d/s8/sqldeveloper-1.2.3.noarch.rpm"
  run_stage "$src" "$d/s8"
  printf "  %-70s " "stage: a symlink at the destination is replaced, never followed or reused (the link target stays untouched)"
  if [[ $STAGE_RC -eq 0 && ! -L $d/s8/sqldeveloper-1.2.3.noarch.rpm && $(cat "$d/s8/sqldeveloper-1.2.3.noarch.rpm") == rpm-bytes && $(cat "$d/victim") == victim-xx ]]; then pass
  else fail "$h: stage symlink" "rc=$STAGE_RC dest: $(cat "$d/s8/sqldeveloper-1.2.3.noarch.rpm" 2>&1) victim: $(cat "$d/victim")"; fi

  printf '#!/bin/sh\nfor last; do :; done\nprintf part >"$last"\n: >"$STAGE_READY"\nsleep 1\nexit 0\n' >"$d/bin-slow/cp"
  chmod +x "$d/bin-slow/cp"
  rm -f "$d/ready"
  env SCHOOL_STAGE_DIR="$d/s9" STAGE_READY="$d/ready" PATH="$d/bin-slow:$PATH" bash "$WORK/$h.stage.sh" "$src" >"$d/out9" 2>&1 &
  pid=$!
  for i in $(seq 1 50); do [[ -e $d/ready ]] && break; sleep 0.1; done
  kill -TERM "$pid" 2>/dev/null
  wait "$pid"
  rc9=$?
  printf "  %-70s " "stage: SIGTERM during the copy exits 143 and removes the temp file; no destination appears"
  if [[ $rc9 -eq 143 && -e $d/ready && -z $(parts_in "$d/s9") && ! -e $d/s9/sqldeveloper-1.2.3.noarch.rpm ]]; then pass
  else fail "$h: stage SIGTERM" "left: $(ls -A "$d/s9" 2>&1 | tr '\n' ' '); out: $(cat "$d/out9")"; fi
  printf "  %-70s " "stage: the script traps EXIT (temp removal), INT (130) and TERM (143)"
  if grep -qF "trap 'kill \"\$cpid\" 2>/dev/null; rm -f -- \"\$tmp\"' EXIT" "$WORK/$h.stage.sh" && grep -qF "trap 'exit 130' INT" "$WORK/$h.stage.sh" && grep -qF "trap 'exit 143' TERM" "$WORK/$h.stage.sh"; then pass
  else fail "$h: stage traps" "one of the EXIT/INT/TERM traps is missing"; fi
}

leftovers_checks() {
  local d="$WORK/$h.leftovers" script="$WORK/$h.leftovers.sh" rc
  rm -rf "$d"
  mkdir -p "$d/home1/year/1st/1-semester" "$d/home1/year/1st/2-semester" "$d/home1/year/2nd/3-semester" "$d/home1/year/2nd/4-semester" \
    "$d/home1/year/3rd/6-semester" "$d/home1/projects" "$d/home1/Documents/year/1st/1-semester" "$d/home1/Projects" "$d/victim-dir" "$d/home2/projects"
  printf keep >"$d/home1/year/2nd/3-semester/keep.txt"
  printf keep >"$d/victim-dir/file"
  ln -s "$d/victim-dir" "$d/home1/year/3rd/5-semester"
  printf keep >"$d/home2/projects/work.txt"
  jq -r .leftovers "$WORK/$h.drvs" | sed -E 's#/nix/store/[a-z0-9]{32}-coreutils[^/ ]*/bin/##g' >"$script"
  printf "  %-70s " "bash -n removeEmptySchoolLeftovers (activation script)"
  if bash -n "$script" 2>"$d/syn.err"; then pass; else fail "$h: leftovers syntax" "$(cat "$d/syn.err")"; fi
  printf "  %-70s " "leftovers: the script uses rmdir only (no rm, find, -delete, -r flag, mv)"
  if file_lacks '(^|[^a-z])(rm|find|mv|chmod|chown)( |$)|-delete' "$script" && grep -qE '(^|[ /])rmdir -- ' "$script"; then pass; else fail "$h: leftovers verbs" "a non-rmdir removal verb is present"; fi

  HOME="$d/home1" bash "$script" >"$d/out1" 2>&1
  rc=$?
  printf "  %-70s " "leftovers: old empty ~/year/... and empty ~/projects are removed bottom-up, exit 0"
  if [[ $rc -eq 0 && ! -e $d/home1/year/1st && ! -e $d/home1/year/2nd/4-semester && ! -e $d/home1/year/3rd/6-semester && ! -e $d/home1/projects ]]; then pass
  else fail "$h: leftovers empty" "left: $(cd "$d/home1" && find year projects 2>&1 | tr '\n' ' ')"; fi
  printf "  %-70s " "leftovers: a non-empty old dir keeps its file and every parent (year, year/2nd)"
  if [[ $(cat "$d/home1/year/2nd/3-semester/keep.txt") == keep && -d $d/home1/year/2nd && -d $d/home1/year ]]; then pass
  else fail "$h: leftovers nonempty" "a non-empty directory or a parent was removed"; fi
  printf "  %-70s " "leftovers: a symlink at an old path is never removed or followed (target intact)"
  if [[ -L $d/home1/year/3rd/5-semester && $(cat "$d/victim-dir/file") == keep && -d $d/home1/year/3rd ]]; then pass
  else fail "$h: leftovers symlink" "the symlink or its target was touched"; fi
  printf "  %-70s " "leftovers: the new layout (~/Documents/year/..., ~/Projects) is untouched, even though empty"
  if [[ -d $d/home1/Documents/year/1st/1-semester && -d $d/home1/Projects ]]; then pass; else fail "$h: leftovers new layout" "an empty dir of the new layout was removed"; fi
  HOME="$d/home2" bash "$script" >"$d/out2" 2>&1
  rc=$?
  printf "  %-70s " "leftovers: a non-empty ~/projects and a home without ~/year are left alone, exit 0"
  if [[ $rc -eq 0 && $(cat "$d/home2/projects/work.txt") == keep ]]; then pass; else fail "$h: leftovers projects" "projects content lost or the script failed"; fi
}

log_control() {
  local d="$WORK/log-control" good bad
  mkdir -p "$d"
  good=$(printf %s 'bash -c x' | base64 -w0)
  printf 'enter 5 0 %s %s\nenter 7 2 %s %s\n' "$good" "$good" "$good" "$(printf %s /r | base64 -w0)" >"$d/ok.log"
  printf 'enter 9 0 %s %s\nenter 7 2 %s %s\nexec 6 0 %s %s\n' "$good" "$good" "$good" "$(printf %s /other | base64 -w0)" "$good" "$good" >"$d/bad.log"
  log_stats "$d/ok.log" /r
  good=$BAD
  log_stats "$d/bad.log" /r
  bad=$BAD
  printf "\n  %-70s " "control: the argument-count analysis flags a split command, a wrong RPM argument and a short podman exec"
  if [[ $good -eq 0 && $bad -eq 3 ]]; then pass; else fail "control argument analysis" "clean log flagged $good, broken log flagged $bad of 3"; fi
}

syntax_check() {
  local h=$1 name=$2 file=$3 out
  printf "  %-70s " "bash -n $name"
  if out=$(bash -n "$file" 2>&1); then pass; else fail "$h: bash -n $name" "$out"; fi
}

write_stubs

echo ""
echo -e "${BOLD}=== school specialisation ===${NC}"

for h in "${HOSTS[@]}"; do
  echo ""
  echo -e "${BOLD}$h${NC}"
  if [[ $(cat "$WORK/$h.rc") -ne 0 ]]; then
    printf "  %-70s " "evaluate $h"
    fail "$h: evaluate" "EVAL ERROR: $(grep -E 'error:' "$WORK/$h.err" | head -3 | tr '\n' ' ')"
    continue
  fi
  while IFS=$'\t' read -r label result; do
    [[ -z $label ]] && continue
    printf "  %-70s " "$label"
    if [[ $result == ok ]]; then pass; else fail "$h: $label" "$result"; fi
  done <"$WORK/$h.report"

  mkdir -p "$WORK/$h.d"
  jq -r 'to_entries[] | "\(.key)\t\(.value | @base64)"' "$WORK/$h.scripts" |
    while IFS=$'\t' read -r name b64; do printf '%s' "$b64" | base64 -d >"$WORK/$h.d/$name"; done
  for f in "$WORK/$h.d"/*; do syntax_check "$h" "$(basename "$f")" "$f"; done

  printf "  %-70s " "rpm-resolve derivation found in the setup script and parses (bash -n)"
  helper_drv=$(jq -r '.helper[0] // empty' "$WORK/$h.drvs")
  if [[ -n $helper_drv ]]; then
    prepare_resolver "$helper_drv"
    if bash -n "$WORK/$h.resolve.sh" 2>"$WORK/$h.resolve.err"; then pass; else fail "$h: rpm-resolve syntax" "$(cat "$WORK/$h.resolve.err")"; fi
  else
    fail "$h: rpm-resolve drv" "no school-sqldeveloper-rpm-resolve derivation in the setup script string context"
    continue
  fi

  for kind in startup deep; do
    for drv in $(jq -r ".$kind[]" "$WORK/$h.drvs"); do
      n=$(basename "$drv" .drv)
      nix derivation show "$drv" | jq -r '.derivations | to_entries[0].value.structuredAttrs.text' >"$WORK/$h.d/$n"
      [[ $kind == deep ]] && DEEP_TEXT="$WORK/$h.d/$n"
      syntax_check "$h" "$n (generated)" "$WORK/$h.d/$n"
      printf "  %-70s " "$n names both containers"
      if grep -q '"school-ubuntu"' "$WORK/$h.d/$n" && grep -q '"school-arch"' "$WORK/$h.d/$n"; then pass
      else fail "$h: $n containers" "school-ubuntu or school-arch missing"; fi
    done
    printf "  %-70s " "$kind check derivation found"
    if [[ $(jq ".$kind | length" "$WORK/$h.drvs") -ge 1 ]]; then pass; else fail "$h: $kind drv" "no derivation in string context"; fi
  done

  printf "  %-70s " "stage-file derivation found in the setup script and parses (bash -n)"
  stage_drv=$(jq -r '.stage[0] // empty' "$WORK/$h.drvs")
  if [[ -n $stage_drv ]]; then
    prepare_stage "$stage_drv"
    if bash -n "$WORK/$h.stage.sh" 2>"$WORK/$h.stage.err"; then pass; else fail "$h: stage syntax" "$(cat "$WORK/$h.stage.err")"; fi
  else
    fail "$h: stage drv" "no school-stage-file derivation in the setup script string context"
    continue
  fi

  stub_run_setup
  stage_checks
  clear_checks
  leftovers_checks
  resolver_checks
  printf "  %-70s " "deep check calls the rpm-resolve helper (and no compgen lookup)"
  if out_has "school-sqldeveloper-rpm-resolve" "$DEEP_TEXT" && out_lacks "compgen" "$DEEP_TEXT"; then pass; else fail "$h: deep helper" "deep check does not call the resolver or still globs itself"; fi
  deep_checks
  sync_checks
  repo_sync_checks school-dotfiles-sync dotfilessync dotfiles https://github.com/nicolkrit999/dotfiles main
  repo_sync_checks school-nix-sync nixsync "$(jq -r '.flakeDir' "$WORK/$h.drvs")" https://github.com/nicolkrit999/nix main
  same_helper_shape_check
done

log_control

printf "\n  %-70s " "control: an unquoted multi-word command splits into several arguments"
set -f
# shellcheck disable=SC2089 # deliberate: the control proves unquoted expansion word-splits under set -f
text="sudo sed -i 's|a|b|' f && echo x"
# shellcheck disable=SC2090 # same deliberate unquoted expansion
set -- enter c -- bash -c $text
set +f
if [[ $# -gt 5 ]]; then pass; else fail "control word splitting" "unquoted text stayed one argument"; fi
printf "  %-70s " "control: bash -n rejects a broken script"
echo 'if then' >"$WORK/broken.sh"
if bash -n "$WORK/broken.sh" 2>/dev/null; then fail "control bash -n" "broken script accepted"; else pass; fi

printf "  %-70s " "control: the fd-9 probe flags a call with fd 9 open and passes one with it closed"
fd9_probe() { [ -e "/proc/$BASHPID/fd/9" ]; }
if ( exec 9>/dev/null; fd9_probe && ! fd9_probe 9>&- ); then pass; else fail "control fd 9 probe" "probe did not tell an open fd 9 from a closed one"; fi
printf "  %-70s " "control: the undefined-command guard records a missing command (also from a subshell)"
: >"$UNDEFINED"
( no_such_function_for_guard_control ) 2>/dev/null
if [[ $(cat "$UNDEFINED") == no_such_function_for_guard_control ]]; then pass; else fail "control undefined guard" "missing command was not recorded"; fi
: >"$UNDEFINED"

printf "  %-70s " "no undefined function or command was called anywhere in this script"
if [[ ! -s $UNDEFINED ]]; then pass; else fail "undefined commands" "called but not defined: $(sort -u "$UNDEFINED" | tr '\n' ' ')"; fi

echo ""
echo -e "${DIM}──────────────────────────────────────────────────────────────────────${NC}"
if [[ $FAIL -eq 0 ]]; then
  echo -e "${GREEN}${BOLD}All $PASS checks passed.${NC}"
  exit 0
fi
echo -e "${RED}${BOLD}FAILURES ($FAIL of $((PASS + FAIL))):${NC}"
for entry in "${FAILURES[@]}"; do
  IFS="|" read -r label detail <<<"$entry"
  echo -e "  ${RED}✗${NC} ${BOLD}$label${NC}"
  echo -e "    ${YELLOW}→ $detail${NC}"
done
exit 1
