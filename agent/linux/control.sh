# Hostdeck agent for Linux.
#
# A client pipes this file to `ssh <host> bash -s`, followed by one line such as
# `hd status` or `hd volume 40`. Nothing is installed on the host and nothing
# here needs sudo. It works on any systemd distro: on a headless server you get
# the stats, services and containers; with a desktop session you also get
# sound, brightness, lock, media and the rest. `hd status` prints `caps=` so the
# client shows only the controls that work on this host.
#
# Output of `hd status` is one `key=value` per line, ending with `end=1`.

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"
ME=$(id -un)
CAPS=""
cap() { CAPS="$CAPS $1"; }
has() { command -v "$1" >/dev/null 2>&1; }
die() { echo "$*" >&2; exit 1; }

# The graphical session on seat0: this user's own one if there is one, otherwise
# whatever is there (usually the login screen).
SID="" SUSER="" SCLASS="" STYPE="" SDESK="" SDISPLAY=""
if has loginctl; then
  SID=$(loginctl list-sessions --no-legend 2>/dev/null | awk -v u="$ME" '$3==u && $4=="seat0"{print $1; exit}')
  [ -n "$SID" ] || SID=$(loginctl list-sessions --no-legend 2>/dev/null | awk '$4=="seat0"{print $1; exit}')
  if [ -n "$SID" ]; then
    eval "$(loginctl show-session "$SID" -p Name -p Class -p Type -p Desktop -p Display 2>/dev/null |
      sed -n 's/^Name=\(.*\)/SUSER="\1"/p; s/^Class=\(.*\)/SCLASS="\1"/p; s/^Type=\(.*\)/STYPE="\1"/p; s/^Desktop=\(.*\)/SDESK="\1"/p; s/^Display=\(.*\)/SDISPLAY="\1"/p')"
  fi
fi
GUI=""
[ "$SUSER" = "$ME" ] && [ "$SCLASS" = user ] && GUI=yes
if [ -n "$GUI" ] && [ -z "$SDESK" ]; then
  for p in gnome-shell:GNOME plasmashell:KDE xfce4-session:Xfce cinnamon:Cinnamon mate-session:MATE sway:Sway Hyprland:Hyprland; do
    pgrep -u "$ME" -x "${p%%:*}" >/dev/null 2>&1 && { SDESK=${p#*:}; break; }
  done
fi
WL=$(ls "$XDG_RUNTIME_DIR"/wayland-? 2>/dev/null | head -1)
[ -n "$WL" ] && export WAYLAND_DISPLAY="${WL##*/}"
export DISPLAY="${DISPLAY:-${SDISPLAY:-:0}}"

# Runs a desktop program detached from this SSH login, inside the user's own
# session manager, so it keeps running and gets the desktop's environment.
detach() {
  if has systemd-run; then
    systemd-run --user --collect -q --setenv=WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-}" \
      --setenv=DISPLAY="$DISPLAY" --setenv=XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" "$@" </dev/null
  else
    setsid nohup "$@" </dev/null >/dev/null 2>&1 &
  fi
}

# ---------- sound ----------
sound_status() {
  if has wpctl && wpctl get-volume @DEFAULT_AUDIO_SINK@ >/dev/null 2>&1; then
    wpctl get-volume @DEFAULT_AUDIO_SINK@ | awk '{print "volume="$2; print "muted="(($3=="[MUTED]")?"true":"false")}'
    cap volume
  elif has pactl && pactl get-sink-volume @DEFAULT_SINK@ >/dev/null 2>&1; then
    v=$(pactl get-sink-volume @DEFAULT_SINK@ | grep -o '[0-9]*%' | head -1 | tr -d %)
    echo "volume=$(awk -v v="$v" 'BEGIN{printf "%.2f", v/100}')"
    [ "$(pactl get-sink-mute @DEFAULT_SINK@ | awk '{print $2}')" = yes ] && echo muted=true || echo muted=false
    cap volume
  elif has amixer && amixer get Master >/dev/null 2>&1; then
    amixer get Master | awk -F'[][]' '/%/{gsub("%","",$2); printf "volume=%.2f\n", $2/100; print "muted="(($4=="off")?"true":"false"); exit}'
    cap volume
  fi
}
set_volume() {
  pct=$1
  case "$pct" in ''|*[!0-9]*) die "Volume must be 0-100." ;; esac
  [ "$pct" -gt 100 ] && pct=100
  if has wpctl && wpctl get-volume @DEFAULT_AUDIO_SINK@ >/dev/null 2>&1; then
    wpctl set-volume @DEFAULT_AUDIO_SINK@ "$(awk -v v="$pct" 'BEGIN{printf "%.2f", v/100}')"
  elif has pactl; then pactl set-sink-volume @DEFAULT_SINK@ "$pct%"
  elif has amixer; then amixer -q set Master "$pct%"
  else die "No sound control found (wpctl, pactl or amixer)."; fi
}
toggle_mute() {
  if has wpctl && wpctl get-volume @DEFAULT_AUDIO_SINK@ >/dev/null 2>&1; then wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle
  elif has pactl; then pactl set-sink-mute @DEFAULT_SINK@ toggle
  elif has amixer; then amixer -q set Master toggle
  else die "No sound control found."; fi
}

# ---------- brightness ----------
BL=$(ls -d /sys/class/backlight/* 2>/dev/null | head -1)
brightness_status() {
  [ -n "$BL" ] || return 0
  echo "bright=$(cat "$BL/brightness") $(cat "$BL/max_brightness")"
  if [ -n "$GUI" ] || has brightnessctl; then cap brightness; fi
}
set_brightness() {
  pct=$1
  case "$pct" in ''|*[!0-9]*) die "Brightness must be 1-100." ;; esac
  [ -n "$BL" ] || die "This host has no backlight."
  max=$(cat "$BL/max_brightness"); v=$(( max * pct / 100 )); [ "$v" -lt 1 ] && v=1
  # logind lets the owner of the active session set the backlight without sudo.
  if [ -n "$GUI" ]; then
    sp=$(busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager GetSession s "$SID" 2>/dev/null | cut -d'"' -f2)
    [ -n "$sp" ] && busctl call org.freedesktop.login1 "$sp" org.freedesktop.login1.Session SetBrightness ssu backlight "${BL##*/}" "$v" && return 0
  fi
  has brightnessctl && { brightnessctl -q set "$v"; return; }
  die "Could not set the brightness."
}

# ---------- media (MPRIS) ----------
MP=/org/mpris/MediaPlayer2
MI=org.mpris.MediaPlayer2.Player
pick_player() {
  P="" PS=""
  for n in $(busctl --user list 2>/dev/null | awk '$1 ~ /^org\.mpris\.MediaPlayer2\./{print $1}'); do
    s=$(busctl --user get-property "$n" $MP $MI PlaybackStatus 2>/dev/null | cut -d'"' -f2)
    [ -z "$P" ] && { P=$n; PS=$s; }
    [ "$s" = Playing ] && { P=$n; PS=$s; break; }
  done
}
meta() {  # meta <json> <key> -> first value
  if has jq; then printf '%s' "$1" | jq -r --arg k "$2" '.data[$k].data | if type=="array" then .[0] else . end // ""' 2>/dev/null
  elif has python3; then printf '%s' "$1" | python3 -c 'import json,sys
d=json.load(sys.stdin)["data"].get(sys.argv[1],{}).get("data","")
print(d[0] if isinstance(d,list) and d else d if isinstance(d,str) else "")' "$2" 2>/dev/null
  fi
}
media_status() {
  [ -n "$GUI" ] && has busctl || return 0
  cap media
  pick_player
  [ -n "$P" ] || return 0
  echo "player=${P#org.mpris.MediaPlayer2.}"
  echo "pstatus=$PS"
  m=$(busctl --user --json=short get-property "$P" $MP $MI Metadata 2>/dev/null)
  echo "title=$(meta "$m" xesam:title | head -1)"
  echo "artist=$(meta "$m" xesam:artist | head -1)"
}
media() {
  case "$1" in play-pause) m=PlayPause ;; next) m=Next ;; previous) m=Previous ;; *) die "Unknown media key." ;; esac
  pick_player
  [ -n "$P" ] || die "Nothing is playing."
  busctl --user call "$P" $MP $MI $m
}

# ---------- browsers ----------
browser_bin() {
  case "$1" in
    brave) for b in brave-browser brave brave-browser-stable; do has $b && { echo $b; return; }; done ;;
    firefox) has firefox && echo firefox ;;
    chrome) for b in google-chrome google-chrome-stable; do has $b && { echo $b; return; }; done ;;
    chromium) for b in chromium chromium-browser; do has $b && { echo $b; return; }; done ;;
    edge) for b in microsoft-edge microsoft-edge-stable; do has $b && { echo $b; return; }; done ;;
    default) has xdg-open && echo xdg-open ;;
  esac
}
browsers_status() {
  [ -n "$GUI" ] || return 0
  found=""
  for b in default brave firefox chrome chromium edge; do
    [ -n "$(browser_bin $b)" ] && { echo "browser=$b"; found=1; }
  done
  [ -n "$found" ] && cap open
  [ -n "$found" ] && cap quit-browser
}
open_url() {  # open_url <url> <browser> <unlock-first 0|1>
  url=$1; b=${2:-default}
  case "$url" in http://*|https://*) ;; *) die "Only http and https links can be opened." ;; esac
  [ -n "$GUI" ] || die "Nobody is logged in to the desktop."
  [ "$3" = 1 ] && loginctl unlock-session "$SID" 2>/dev/null
  bin=$(browser_bin "$b"); [ -n "$bin" ] || die "That browser isn't installed."
  case "$b" in
    firefox) detach env MOZ_ENABLE_WAYLAND=1 "$bin" "$url" ;;
    default) detach "$bin" "$url" ;;
    *) detach "$bin" --ozone-platform-hint=auto --autoplay-policy=no-user-gesture-required "$url" ;;
  esac
}
quit_browser() {
  case "$1" in
    brave) pkill -x brave || true ;; firefox) pkill -x firefox || true ;;
    chrome) pkill -x chrome || true ;; chromium) pkill -x chromium || pkill -x chromium-browse || true ;;
    edge) pkill -x msedge || true ;; *) die "Pick a browser." ;;
  esac
}

# ---------- GNOME settings ----------
gs() { gsettings "$@" 2>/dev/null; }
gnome_status() {
  [ -n "$GUI" ] && has gsettings || return 0
  v=$(gs get org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type | tr -d "'")
  [ -n "$v" ] && { [ "$v" = nothing ] && echo awake=true || echo awake=false; cap awake; }
  v=$(gs get org.gnome.settings-daemon.plugins.color night-light-enabled)
  [ -n "$v" ] && { echo "night=$v"; cap night; }
  v=$(gs get org.gnome.desktop.notifications show-banners)
  [ -n "$v" ] && { [ "$v" = false ] && echo dnd=true || echo dnd=false; cap dnd; }
}
onoff() { case "$1" in 1|true|on) echo true ;; 0|false|off) echo false ;; *) die "Expected on or off." ;; esac; }

# ---------- services ----------
# HOSTDECK_SERVICES lists units to show, separated by spaces: `user:name` for a
# systemd --user unit, `name` or `system:name` for a system unit.
services_status() {
  has systemctl || return 0
  for s in ${HOSTDECK_SERVICES:-}; do
    case "$s" in user:*) u=${s#user:}; st=$(systemctl --user is-active "$u" 2>/dev/null) ;;
                 *) u=${s#system:}; st=$(systemctl is-active "$u" 2>/dev/null) ;; esac
    echo "svc=$s|${st:-unknown}"
  done
  cap services
}
service() {  # service <start|stop|restart> <user:name|system:name>
  case "$1" in start|stop|restart) ;; *) die "Unknown service action." ;; esac
  case "$2" in
    user:*) systemctl --user "$1" "${2#user:}" ;;
    *) systemctl "$1" "${2#system:}" 2>/dev/null || sudo -n systemctl "$1" "${2#system:}" ||
         die "System services need root. Allow it with a sudoers rule, or use a user service." ;;
  esac
}

# ---------- status ----------
status() {
  echo "os=linux"
  echo "host=$(hostname)"
  [ -r /etc/os-release ] && echo "distro=$(. /etc/os-release; echo "${PRETTY_NAME:-$NAME}")"
  echo "kernel=$(uname -r)"
  echo "arch=$(uname -m)"
  [ -n "$SDESK$STYPE" ] && echo "desktop=${SDESK:-desktop} (${STYPE:-unknown})"
  echo "uptime=$(cut -d. -f1 /proc/uptime)"
  read -r _ a b c d e f g h _ < /proc/stat; echo "cpu=$((a+b+c+d+e+f+g+h)) $((d+e))"
  echo "load=$(cut -d' ' -f1-3 /proc/loadavg)"
  echo "ncpu=$(nproc)"
  awk '/^MemTotal/{t=$2}/^MemAvailable/{a=$2}/^SwapTotal/{st=$2}/^SwapFree/{sf=$2}END{print "mem="t" "a; print "swap="st" "sf}' /proc/meminfo
  echo "disk=$(df -B1 --output=size,used,avail / 2>/dev/null | tail -1 | xargs)"
  has nvidia-smi && echo "gpu=$(nvidia-smi --query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw --format=csv,noheader,nounits 2>/dev/null | head -1)"
  for z in /sys/class/hwmon/hwmon*; do
    n=$(cat "$z/name" 2>/dev/null)
    case "$n" in
      coretemp|k10temp|zenpower|cpu_thermal|soc_thermal) echo "cputemp=$(cat "$z/temp1_input" 2>/dev/null)" ;;
      nvme) echo "nvmetemp=$(cat "$z/temp1_input" 2>/dev/null)" ;;
    esac
    for f in "$z"/fan*_input; do [ -e "$f" ] && echo "fan=$(cat "$f" 2>/dev/null)"; done
  done
  B=$(ls -d /sys/class/power_supply/BAT* 2>/dev/null | head -1)
  [ -n "$B" ] && echo "bat=$(cat "$B/capacity") $(cat "$B/status")"
  IF=$(ip route show default 2>/dev/null | awk '{print $5; exit}')
  if [ -n "$IF" ]; then
    echo "ip=$(ip -4 -o addr show dev "$IF" 2>/dev/null | awk '{print $4; exit}' | cut -d/ -f1)"
    has iw && echo "wifi=$(iw dev "$IF" link 2>/dev/null | awk '/SSID:/{sub(/^[^:]*: /,""); s=$0}/signal:/{g=$2}END{print g"|"s}')"
    awk -v i="$IF:" '$1==i{print "net="$2" "$10}' /proc/net/dev
  fi
  has tailscale && echo "vpn=$(tailscale ip -4 2>/dev/null | head -1)"

  # The seat0 session: user (logged in), greeter (login screen) or nothing.
  echo "seat=${SCLASS:-none}"
  if [ -n "$GUI" ]; then
    echo "locked=$(loginctl show-session "$SID" -p LockedHint --value 2>/dev/null)"
    cap lock; cap unlock
  fi
  if [ "$SCLASS" = greeter ] && [ -x /usr/local/sbin/hostdeck-desktop-login ] &&
     sudo -n -l /usr/local/sbin/hostdeck-desktop-login >/dev/null 2>&1; then
    cap login
  fi
  [ -n "$GUI" ] && sound_status
  brightness_status
  media_status
  browsers_status
  gnome_status
  if has powerprofilesctl; then
    p=$(powerprofilesctl get 2>/dev/null) && [ -n "$p" ] && { echo "profile=$p"; cap profile; }
  fi
  [ -n "$GUI" ] && has notify-send && cap notify
  if has docker && docker info >/dev/null 2>&1 </dev/null; then
    docker ps -a --format 'docker={{.Names}}|{{.State}}|{{.Status}}' 2>/dev/null </dev/null
    cap docker
  fi
  services_status
  ps -eo pcpu,pmem,comm --sort=-pcpu --no-headers | head -5 | awk '{print "proc="$1"|"$2"|"$3}'
  has systemctl && { cap sleep; cap shutdown; }
  echo "caps=$(echo $CAPS)"
  echo "end=1"
}

hd() {
  c=$1; shift
  case "$c" in
    status) status ;;
    volume) set_volume "$1" ;;
    mute) toggle_mute ;;
    brightness) set_brightness "$1" ;;
    lock) loginctl lock-session "$SID" ;;
    unlock) loginctl unlock-session "$SID" ;;
    login) sudo -n /usr/local/sbin/hostdeck-desktop-login ;;
    media) media "$1" ;;
    open) open_url "$1" "$2" "$3" ;;
    quit-browser) quit_browser "$1" ;;
    profile)
      case "$1" in power-saver|balanced|performance) ;; *) die "Unknown power mode." ;; esac
      # polkit refuses this from a plain SSH login; the user's session manager is allowed.
      systemd-run --user --wait --collect --pipe -q powerprofilesctl set "$1" </dev/null ;;
    awake) [ "$(onoff "$1")" = true ] && t=nothing || t=suspend
           gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type "$t" ;;
    night) gsettings set org.gnome.settings-daemon.plugins.color night-light-enabled "$(onoff "$1")" ;;
    dnd) [ "$(onoff "$1")" = true ] && v=false || v=true
         gsettings set org.gnome.desktop.notifications show-banners "$v" ;;
    notify) notify-send -a Hostdeck "${2:-Hostdeck}" "$1" ;;
    docker)
      case "$1" in start|stop|restart) docker "$1" "$2" </dev/null ;; *) die "Unknown docker action." ;; esac ;;
    service) service "$1" "$2" ;;
    # Run through the user's session manager, so logind doesn't treat it as a remote request.
    sleep) systemd-run --user --collect -q systemctl suspend </dev/null ;;
    shutdown) systemd-run --user --collect -q systemctl poweroff </dev/null ;;
    *) die "This host doesn't support \"$c\"." ;;
  esac
}
