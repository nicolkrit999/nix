# waybar-panel: the bar opens one panel at a time. Every opener goes through here.
#   toggle calendar|control-center|shelf CMD...   popup: CMD starts it when it is not resident yet
#   toggle notifications                    swaync's panel
#   toggle performance|volume|network|bluetooth|airplane-menu CMD...
#                                           window or menu; CMD has to reach `run` with the same name
#   run NAME CMD...                         note the pid this bar opened, then become CMD (unless closed meanwhile)
#   close [NAME]                            close every panel, except NAME

state=${XDG_RUNTIME_DIR:?}/waybar-panel
panels="calendar control-center shelf notifications performance volume network bluetooth airplane-menu"

started_at() {
  local stat
  stat=$(cat "/proc/$1/stat" 2>/dev/null) || return 1
  read -ra stat <<<"${stat##*) }"
  echo "${stat[19]}"
}

# Note the current process for NAME and become CMD.
become() {
  # Read outside $(...), where BASHPID is the substitution's own.
  local me=$BASHPID
  echo "$me $(started_at "$me")" >"$state/$1"
  exec "${@:2}"
}

# The pid of what this bar opened, as long as it is still that process.
pid_of() {
  local pid start
  { read -r pid start <"$state/$1"; } 2>/dev/null || return 1
  [[ $(started_at "$pid") == "$start" ]] && echo "$pid"
}

popup() {
  local name
  case $1 in
    calendar) name=WaybarCalendar ;;
    control-center) name=WaybarControlCenter ;;
    shelf) name=WaybarShelf ;;
  esac
  busctl --user call "dev.krit.$name" "/dev/krit/$name" org.freedesktop.Application "${@:2}" >/dev/null 2>&1
}

close_one() {
  local pid
  case $1 in
    calendar | control-center | shelf)
      # A popup that is still starting is not on the bus yet.
      if ! popup "$1" ActivateAction 'sava{sv}' close 0 0; then
        if pid=$(pid_of "$1"); then kill "$pid" 2>/dev/null || true; fi
        rm -f "$state/$1"
      fi
      ;;
    notifications) swaync-client -cp -sw >/dev/null 2>&1 || true ;;
    airplane-menu)
      # The list is vicinae's window, the process noted is only its client.
      if pid=$(pid_of "$1"); then
        vicinae close >/dev/null 2>&1 || true
        pkill -P "$pid" 2>/dev/null || true
        kill "$pid" 2>/dev/null || true
      fi
      rm -f "$state/$1"
      ;;
    *)
      if pid=$(pid_of "$1"); then kill "$pid" 2>/dev/null || true; fi
      rm -f "$state/$1"
      ;;
  esac
}

close_except() {
  local panel
  for panel in $panels; do
    [[ $panel == "${1:-}" ]] || close_one "$panel"
  done
}

mkdir -p "$state"
# One click at a time: the next one sees what this one opened. Whatever is started must not keep the lock.
if [[ ${1:-} != run ]]; then
  exec 9>"$state/lock"
  flock 9
fi

case ${1:-} in
  close) close_except "${2:-}" ;;
  run)
    # toggle noted the launcher before starting it; no note means the panel was closed while starting.
    [[ -e $state/$2 ]] || exit 0
    become "$2" "${@:3}"
    ;;
  toggle)
    name=$2
    shift 2
    case $name in
      calendar | control-center | shelf)
        close_except "$name"
        if ! popup "$name" Activate 'a{sv}' 0; then
          # Not on the bus: either still starting, and this click closes it, or not running.
          if pid_of "$name" >/dev/null; then close_one "$name"; else become "$name" "$@" 9>&-; fi
        fi
        ;;
      notifications)
        close_except "$name"
        exec swaync-client -t -sw 9>&-
        ;;
      performance | volume | network | bluetooth | airplane-menu)
        if pid_of "$name" >/dev/null; then
          close_one "$name"
        else
          close_except "$name"
          # A window closed by hand leaves its note behind, which would satisfy the wait below.
          rm -f "$state/$name"
          become "$name" setsid "$@" 9>&- &
          # Noted before the lock is given up.
          until [[ -s $state/$name ]]; do sleep 0.01; done
        fi
        ;;
      *) echo "waybar-panel: unknown panel $name" >&2 && exit 2 ;;
    esac
    ;;
  *) echo "usage: waybar-panel toggle|run|close" >&2 && exit 2 ;;
esac
