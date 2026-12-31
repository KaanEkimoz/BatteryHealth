#!/bin/bash
# Restores stock charging and removes the daemon. Run: sudo scripts/uninstall-daemon.sh
set -uo pipefail
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
LABEL=com.kaanusta.batteryhealth.service
OLD=com.kaanusta.batteryhealth.daemon # label up to 1.5; still the binary's name
/Library/PrivilegedHelperTools/$OLD reset 2>/dev/null
launchctl bootout system/$OLD 2>/dev/null
launchctl bootout system/$LABEL 2>/dev/null
rm -f /Library/LaunchDaemons/$OLD.plist /Library/LaunchDaemons/$LABEL.plist /Library/PrivilegedHelperTools/$OLD
echo "Removed. Config left in /Library/Application Support/BatteryHealth"
