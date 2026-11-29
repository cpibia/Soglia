#!/bin/bash
# Removes the app, the sogliad daemon and the soglia command, reconnects the
# adapter and turns the macOS charge limit off. Settings, history and logs
# are kept unless --purge is given.
set -euo pipefail

LABEL=app.soglia.daemon
APP_DIR="/Library/Application Support/Soglia"
LOG_DIR=/Library/Logs/Soglia

if [[ $EUID -ne 0 ]]; then
	echo "Run with sudo: sudo $0 [--purge]" >&2
	exit 1
fi

# bootout sends SIGTERM: sogliad reconnects the adapter before exiting.
if launchctl print "system/$LABEL" >/dev/null 2>&1; then
	launchctl bootout "system/$LABEL" || true
fi
if [[ -x "$APP_DIR/sogliad" ]]; then
	"$APP_DIR/sogliad" reset || true
fi
pkill -x Soglia || true
rm -f "/Library/LaunchDaemons/$LABEL.plist" "$APP_DIR/sogliad" "$APP_DIR/VERSION" /usr/local/bin/soglia /var/run/soglia.sock
rm -rf /Applications/Soglia.app
user="$(stat -f %Su /dev/console)"
if [[ -n "$user" && "$user" != root ]]; then
	rm -f "$(eval echo "~$user")/Library/LaunchAgents/app.soglia.app.plist"
fi
pkgutil --forget app.soglia.pkg >/dev/null 2>&1 || true

if [[ ${1:-} == --purge ]]; then
	rm -rf "$APP_DIR" "$LOG_DIR"
	echo "Soglia removed, settings, history and logs deleted."
else
	echo "Soglia removed. Settings and history kept in $APP_DIR, logs in $LOG_DIR."
fi
