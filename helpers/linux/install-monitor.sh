#!/bin/sh
# Installs and starts hostdeck-monitor as a systemd --user service (no sudo needed).
# It keeps 24 hours of temperatures and network totals for the Health tab.
# Run it on the Linux host: sh helpers/linux/install-monitor.sh
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$HOME/.local/bin" "$HOME/.config/systemd/user"
cp "$DIR/hostdeck-monitor.py" "$HOME/.local/bin/hostdeck-monitor.py"
chmod +x "$HOME/.local/bin/hostdeck-monitor.py"

cat > "$HOME/.config/systemd/user/hostdeck-monitor.service" <<'UNIT'
[Unit]
Description=Hostdeck monitor (24 h temperatures and network totals)
After=network.target

[Service]
Type=simple
ExecStart=/usr/bin/python3 %h/.local/bin/hostdeck-monitor.py
Restart=always
RestartSec=3
Nice=15

[Install]
WantedBy=default.target
UNIT

export XDG_RUNTIME_DIR="/run/user/$(id -u)"
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
systemctl --user daemon-reload
systemctl --user enable hostdeck-monitor.service
# restart, not `enable --now`: that leaves an older copy running when this updates it
systemctl --user restart hostdeck-monitor.service
systemctl --user is-active hostdeck-monitor.service
