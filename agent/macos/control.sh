# Hostdeck agent for macOS.
#
# A client pipes this file to `ssh <host> bash -s` (turn on Remote Login in
# System Settings > General > Sharing), followed by one line such as
# `hd status`. Nothing is installed and nothing needs sudo. Written for the
# bash 3.2 that ships with macOS.
#
# Some actions talk to apps through AppleScript (media keys, shut down). The
# first time, macOS asks on the Mac's own screen whether "sshd-keygen-wrapper"
# may control that app; allow it once and it keeps working.
#
# Output of `hd status` is one `key=value` per line, ending with `end=1`.

export PATH="/usr/local/bin:/opt/homebrew/bin:$PATH"
CAPS=""
cap() { CAPS="$CAPS $1"; }
has() { command -v "$1" >/dev/null 2>&1; }
die() { echo "$*" >&2; exit 1; }
STATE="$HOME/Library/Caches/hostdeck"

CONSOLE=$(stat -f %Su /dev/console 2>/dev/null)
ME=$(id -un)
GUI=""
[ "$CONSOLE" = "$ME" ] && GUI=yes

# ---------- media: Music, Spotify ----------
running() { pgrep -xq "$1"; }
player() {
  for a in Spotify Music; do running "$a" && { echo "$a"; return; }; done
}
media_status() {
  [ -n "$GUI" ] || return 0
  cap media
  a=$(player); [ -n "$a" ] || return 0
  # Reading the player's state needs the Automation permission; stay quiet if it isn't given yet.
  r=$(osascript -e "tell application \"$a\" to (player state as text) & \"|\" & (name of current track) & \"|\" & (artist of current track)" 2>/dev/null) || return 0
  echo "player=$(echo "$a" | tr '[:upper:]' '[:lower:]')"
  case "${r%%|*}" in playing) echo pstatus=Playing ;; paused) echo pstatus=Paused ;; *) echo pstatus=Stopped ;; esac
  r=${r#*|}; echo "title=${r%%|*}"; echo "artist=${r#*|}"
}
media() {
  a=$(player); [ -n "$a" ] || die "Neither Music nor Spotify is open."
  case "$1" in
    play-pause) osascript -e "tell application \"$a\" to playpause" ;;
    next) osascript -e "tell application \"$a\" to next track" ;;
    previous) osascript -e "tell application \"$a\" to previous track" ;;
    *) die "Unknown media key." ;;
  esac
}

# ---------- browsers ----------
app_for() {
  case "$1" in
    safari) echo "Safari" ;; brave) echo "Brave Browser" ;; firefox) echo "Firefox" ;;
    chrome) echo "Google Chrome" ;; chromium) echo "Chromium" ;; edge) echo "Microsoft Edge" ;;
  esac
}
app_installed() {
  [ -d "/Applications/$1.app" ] || [ -d "$HOME/Applications/$1.app" ] || [ -d "/System/Applications/$1.app" ] || [ -d "/System/Volumes/Preboot/Cryptexes/App/System/Applications/$1.app" ]
}
browsers_status() {
  [ -n "$GUI" ] || return 0
  echo browser=default
  for b in safari brave firefox chrome chromium edge; do
    app_installed "$(app_for $b)" && echo "browser=$b"
  done
  cap open; cap quit-browser
}
open_url() {
  case "$1" in http://*|https://*) ;; *) die "Only http and https links can be opened." ;; esac
  [ -n "$GUI" ] || die "Nobody is logged in on this Mac."
  if [ "${2:-default}" = default ]; then open "$1"; else open -a "$(app_for "$2")" "$1"; fi
}
quit_browser() {
  a=$(app_for "$1"); [ -n "$a" ] || die "Pick a browser."
  osascript -e "tell application \"$a\" to quit" 2>/dev/null || pkill -x "$a" || true
}

# ---------- stay awake (caffeinate) ----------
awake_pid() { p=$(cat "$STATE/caffeinate.pid" 2>/dev/null) && kill -0 "$p" 2>/dev/null && echo "$p"; }
set_awake() {
  case "$1" in
    1|true|on)
      [ -n "$(awake_pid)" ] && return 0
      mkdir -p "$STATE"
      nohup caffeinate -dimsu >/dev/null 2>&1 </dev/null &
      echo $! > "$STATE/caffeinate.pid" ;;
    0|false|off) p=$(awake_pid); [ -n "$p" ] && kill "$p"; rm -f "$STATE/caffeinate.pid" ;;
    *) die "Expected on or off." ;;
  esac
}

# ---------- services (launchd agents) ----------
# HOSTDECK_SERVICES lists launchd labels to show, separated by spaces: `user:label`
# for an agent in your login session, `system:label` for a daemon (read only).
services_status() {
  uid=$(id -u)
  for s in ${HOSTDECK_SERVICES:-}; do
    case "$s" in
      system:*) l=${s#system:}; d="system/$l" ;;
      *) l=${s#user:}; d="gui/$uid/$l" ;;
    esac
    st=$(launchctl print "$d" 2>/dev/null | awk -F'= ' '/^\tstate = /{print $2; exit}')
    case "$st" in running) st=active ;; "") st=unknown ;; *) st=inactive ;; esac
    echo "svc=$s|$st"
  done
  cap services
}
service() {
  uid=$(id -u)
  case "$2" in system:*) die "System daemons need root." ;; esac
  l=${2#user:}
  case "$1" in
    restart|start) launchctl kickstart -k "gui/$uid/$l" ;;
    stop) launchctl kill TERM "gui/$uid/$l" ;;
    *) die "Unknown service action." ;;
  esac
}

# ---------- status ----------
status() {
  echo "os=macos"
  echo "host=$(scutil --get ComputerName 2>/dev/null || hostname)"
  echo "distro=macOS $(sw_vers -productVersion)"
  echo "kernel=Darwin $(uname -r)"
  echo "arch=$(uname -m)"
  boot=$(sysctl -n kern.boottime | sed 's/^{ sec = \([0-9]*\),.*/\1/')
  echo "uptime=$(( $(date +%s) - boot ))"
  n=$(sysctl -n hw.logicalcpu)
  echo "ncpu=$n"
  ps -A -o %cpu= | awk -v n="$n" '{s+=$1} END {v=s/n/100; if (v>1) v=1; printf "cpupct=%.3f\n", v}'
  echo "load=$(sysctl -n vm.loadavg | tr -d '{}' | xargs)"
  ps_=$(sysctl -n hw.pagesize); tot=$(sysctl -n hw.memsize)
  vm_stat | awk -v ps="$ps_" -v t="$tot" '
    /Pages free/{f=$3} /Pages inactive/{i=$3} /Pages speculative/{s=$3} /Pages purgeable/{p=$3}
    END{gsub(/\./,"",f); gsub(/\./,"",i); gsub(/\./,"",s); gsub(/\./,"",p);
        printf "mem=%d %d\n", t/1024, (f+i+s+p)*ps/1024}'
  sysctl -n vm.swapusage | awk '{
    t=$3; f=$9; mt=(t ~ /G/)?1048576:1024; mf=(f ~ /G/)?1048576:1024; gsub(/[MG]/,"",t); gsub(/[MG]/,"",f);
    printf "swap=%d %d\n", t*mt, f*mf}'
  vol=/; [ -d /System/Volumes/Data ] && vol=/System/Volumes/Data
  df -k "$vol" | awk 'NR==2{printf "disk=%.0f %.0f %.0f\n", $2*1024, ($2-$4)*1024, $4*1024}'
  pmset -g batt 2>/dev/null | awk -F'\t' '/InternalBattery/{split($2,a,"; "); gsub("%","",a[1]);
    st=a[2]; if (st=="charged") st="Full"; else if (st=="charging") st="Charging"; else if (st=="discharging") st="Discharging"; else if (st=="finishing charge") st="Charging";
    print "bat=" a[1] " " st}'
  IF=$(route -n get default 2>/dev/null | awk '/interface:/{print $2}')
  if [ -n "$IF" ]; then
    echo "ip=$(ipconfig getifaddr "$IF" 2>/dev/null)"
    netstat -ibn -I "$IF" 2>/dev/null | awk '$3 ~ /^<Link/ {print "net=" $7 " " $10; exit}'
  fi
  TS=$(command -v tailscale || echo /Applications/Tailscale.app/Contents/MacOS/Tailscale)
  [ -x "$TS" ] && echo "vpn=$("$TS" ip -4 2>/dev/null | head -1)"

  if [ "$CONSOLE" = root ] || [ -z "$CONSOLE" ]; then echo seat=greeter
  elif [ -n "$GUI" ]; then echo seat=user
  else echo seat=other; fi
  if [ -n "$GUI" ]; then
    l=$(ioreg -n Root -d1 -a 2>/dev/null | grep -A1 CGSSessionScreenIsLocked | grep -c '<true/>')
    [ "$l" -gt 0 ] && echo locked=yes || echo locked=no
    cap lock   # macOS can't be unlocked remotely, by design
    osascript -e 'get volume settings' 2>/dev/null | awk -F', ' '{
      for (i=1;i<=NF;i++){split($i,kv,":"); if (kv[1]=="output volume") v=kv[2]; if (kv[1]=="output muted") m=kv[2]}
      if (v!="" && v!="missing value") {printf "volume=%.2f\nmuted=%s\n", v/100, m}}'
    cap volume
    if has brightness; then
      brightness -l 2>/dev/null | awk '/brightness/{printf "bright=%d 100\n", $4*100; exit}'
      cap brightness
    fi
    cap notify
  fi
  media_status
  browsers_status
  if [ -n "$(awake_pid)" ]; then echo awake=true; else echo awake=false; fi
  cap awake
  lp=$(pmset -g 2>/dev/null | awk '/lowpowermode/{print $2}')
  [ "$lp" = 1 ] && echo profile=power-saver
  [ "$lp" = 0 ] && echo profile=balanced
  if has docker && docker info >/dev/null 2>&1 </dev/null; then
    docker ps -a --format 'docker={{.Names}}|{{.State}}|{{.Status}}' 2>/dev/null </dev/null
    cap docker
  fi
  services_status
  ps -Arco pcpu=,pmem=,comm= | head -5 | awk '{c=$1; m=$2; $1=""; $2=""; sub(/^ +/,""); print "proc=" c "|" m "|" $0}'
  cap sleep; [ -n "$GUI" ] && cap shutdown
  echo "caps=$(echo $CAPS)"
  echo "end=1"
}

hd() {
  c=$1; shift
  case "$c" in
    status) status ;;
    volume)
      case "$1" in ''|*[!0-9]*) die "Volume must be 0-100." ;; esac
      osascript -e "set volume output volume $1" ;;
    mute) osascript -e 'set volume output muted (not (output muted of (get volume settings)))' ;;
    brightness)
      case "$1" in ''|*[!0-9]*) die "Brightness must be 1-100." ;; esac
      brightness "$(awk -v v="$1" 'BEGIN{printf "%.2f", v/100}')" ;;
    lock) pmset displaysleepnow ;;
    unlock) die "macOS doesn't allow unlocking the screen remotely." ;;
    media) media "$1" ;;
    open) open_url "$1" "$2" ;;
    quit-browser) quit_browser "$1" ;;
    awake) set_awake "$1" ;;
    notify)
      t=$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'); h=$(printf '%s' "${2:-Hostdeck}" | sed 's/\\/\\\\/g; s/"/\\"/g')
      osascript -e "display notification \"$t\" with title \"$h\"" ;;
    docker)
      case "$1" in start|stop|restart) docker "$1" "$2" </dev/null ;; *) die "Unknown docker action." ;; esac ;;
    service) service "$1" "$2" ;;
    sleep) pmset sleepnow ;;
    shutdown) osascript -e 'tell application "System Events" to shut down' ;;
    *) die "This host doesn't support \"$c\"." ;;
  esac
}
