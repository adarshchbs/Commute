#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")"
[[ $EUID == 0 ]] || { echo "Run with sudo" >&2; exit 1; }
[[ ${SUDO_UID:-0} =~ ^[0-9]+$ && ${SUDO_UID:-0} -ge 500 && ${SUDO_GID:-} =~ ^[0-9]+$ ]] || {
    echo "Use sudo from your own desktop account." >&2
    exit 1
}
name=local.commute-sleep
helper=/Library/PrivilegedHelperTools/$name
plist=/Library/LaunchDaemons/$name.plist
config="/Library/Application Support/$name"
log=/var/log/$name.log
check_open() {
    local power
    power="$(ioreg -r -k AppleClamshellState -d 1)"
    if [[ -e "$helper.active" || -e "$helper.cooling" || "$power" != *'"AppleClamshellState" = No'* || "$power" != *'"SleepDisabled" = No'* ]]; then
        echo "Session active. Reopen the lid and let normal sleep resume before installing." >&2
        exit 1
    fi
}
check_open
shasum -a 256 -c checksums
plutil -lint "$name.plist"
./commute --probe
[[ ! -L "$config" && ! -L "$helper" && ! -L "$plist" ]]
if [[ ! -e "$config" ]]; then
    install -d -o root -g wheel -m 755 "$config"
    printf '1 120 50 35\n' > "$config/limits"
    chmod 600 "$config/limits"
    chown "$SUDO_UID:$SUDO_GID" "$config/limits"
fi
[[ "$(stat -f '%u:%Lp' "$config")" == '0:755' ]]
[[ "$(stat -f %u "$config/limits")" == "$SUDO_UID" ]] || {
    echo "Another user owns the installed settings." >&2
    exit 1
}
if [[ ! -e "$config/precool" && ! -L "$config/precool" ]]; then
    mkfifo -m 600 "$config/precool"
    chown "$SUDO_UID:$SUDO_GID" "$config/precool"
fi
[[ -p "$config/precool" && ! -L "$config/precool" &&
   "$(stat -f '%u:%Lp:%l' "$config/precool")" == "$SUDO_UID:600:1" ]]
staging="$(mktemp -d /Library/PrivilegedHelperTools/commute.XXXXXXXX)"
install -o root -g wheel -m 755 commute "$staging/commute"
install -o root -g wheel -m 644 "$name.plist" "$staging/$name.plist"
(cd "$staging" && shasum -a 256 -c -) < checksums
codesign --verify "$staging/commute"
"$staging/commute" --test
"$staging/commute" --json | plutil -extract valid raw -o - - | grep -qx true
if [[ -f "$helper" ]]; then
    cmp "$staging/$name.plist" "$plist"
    cp -p "$helper" "$staging/previous"
fi
check_open
if launchctl print "system/$name" >/dev/null 2>&1; then
    launchctl bootout system "$plist"
fi
rollback() {
    if [[ -f "$staging/previous" ]]; then
        if launchctl print "system/$name" >/dev/null 2>&1; then launchctl bootout system "$plist"; fi
        mv -f "$staging/previous" "$helper"
        launchctl bootstrap system "$plist"
        echo "Restored previous helper" >&2
    fi
}
trap rollback ERR
mv -f "$staging/commute" "$helper"
mv -f "$staging/$name.plist" "$plist"
if [[ ! -f "$log" ]]; then touch "$log"; chmod 644 "$log"; fi
launchctl bootstrap system "$plist"
sleep 1
launchctl print "system/$name" | grep 'state = running'
"$helper"
trap - ERR
if [[ -f "$staging/previous" ]]; then unlink "$staging/previous"; fi
rmdir "$staging"
