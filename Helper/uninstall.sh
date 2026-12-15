#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
[[ $EUID == 0 ]] || { echo "Run with sudo" >&2; exit 1; }
name=local.commute-sleep
helper=/Library/PrivilegedHelperTools/$name
plist=/Library/LaunchDaemons/$name.plist
if launchctl print "system/$name" >/dev/null 2>&1; then
    launchctl bootout system "$plist"
fi
if [[ -e "$helper.active" || -e "$helper.cooling" ]]; then
    "$helper" --recover
fi
pipe="/Library/Application Support/$name/precool"
if [[ -p "$pipe" && ! -L "$pipe" ]]; then unlink "$pipe"; fi
if [[ -e "$plist" ]]; then unlink "$plist"; fi
if [[ -e "$helper" ]]; then unlink "$helper"; fi
echo "Removed the commute helper. The session log is in /var/log/$name.log"
