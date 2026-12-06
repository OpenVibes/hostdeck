#!/bin/bash
# Optional: lets Hostdeck's "Log in" button log a user in from the GDM login
# screen (for example after a reboot), then lock the screen.
#
# Installs hostdeck-desktop-login and a sudoers rule that lets that one user run
# it, and only it, with no arguments, without a password. Run on the Linux host:
#
#   sudo bash helpers/linux/install-desktop-login.sh [user]
#
# The user defaults to the one who ran sudo. To undo:
#   sudo rm /usr/local/sbin/hostdeck-desktop-login /etc/sudoers.d/hostdeck-desktop-login
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Run with sudo." >&2; exit 1; }
U=${1:-${SUDO_USER:-}}
[ -n "$U" ] && [ "$U" != root ] || { echo "Name the user: sudo bash $0 <user>" >&2; exit 1; }
id "$U" >/dev/null 2>&1 || { echo "No such user: $U" >&2; exit 1; }
case "$U" in *[!a-z0-9._-]*) echo "Unexpected characters in the user name." >&2; exit 1 ;; esac
D=$(cd "$(dirname "$0")" && pwd)

T=$(mktemp)
sed "s/__HOSTDECK_USER__/$U/" "$D/hostdeck-desktop-login" > "$T"
install -o root -g root -m 0755 "$T" /usr/local/sbin/hostdeck-desktop-login
rm -f "$T"

R=$(mktemp)
printf '%s\n' \
  '# Hostdeck "Log in" button: exactly one root-owned script, no arguments allowed (the "").' \
  "$U ALL=(root) NOPASSWD: /usr/local/sbin/hostdeck-desktop-login \"\"" > "$R"
visudo -cf "$R"
install -o root -g root -m 0440 "$R" /etc/sudoers.d/hostdeck-desktop-login
rm -f "$R"
visudo -c >/dev/null && echo "Installed for $U. Test: sudo -n /usr/local/sbin/hostdeck-desktop-login"
