#!/system/bin/sh
# ZeroTier Root Service - lets a freshly installed update take over without a reboot.
#
# KernelSU unpacks an update next to the running module and swaps the two folders at the next
# boot. When an earlier version is running, customize.sh starts a copy of this script,
# detached; it does the same swap right away and restarts the service loop. The daemon itself
# is only restarted when its binary changed, so an update of the scripts or the page does not
# interrupt the ZeroTier link.
#
# $1 = process ID of the installer, which has to finish first.

ID=zerotier_root
LIVE=/data/adb/modules/$ID
NEW=/data/adb/modules_update/$ID
ZTROOT=/data/adb/zerotier-one
OLDCOPY=$ZTROOT/.previous-module
LOG=$ZTROOT/zerotier_root.log

note() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') update: $*" >> "$LOG"
    /system/bin/log -t ZeroTierRoot "update: $*"
}

# Out of the installer's control group, which Android may end as a whole, and deaf to its
# hangup signal.
if [ -w /sys/fs/cgroup/cgroup.procs ]; then echo $$ > /sys/fs/cgroup/cgroup.procs; fi
trap '' HUP PIPE

# The installer still writes into both folders until it exits.
n=0
while [ -n "$1" ] && [ -d "/proc/$1" ] && [ "$n" -lt 120 ]; do sleep 1; n=$((n + 1)); done
sleep 3
if [ ! -f "$NEW/service.sh" ] || [ ! -f "$NEW/module.prop" ] || [ ! -x "$NEW/bin/zerotier-one" ]; then
    note "no complete update found; nothing changed"
    rm -f "$ZTROOT/.hotswap.sh"
    exit 0
fi
version=$(sed -n 's/^version=//p' "$NEW/module.prop" | head -n 1)

# Let a run that is in progress finish: the lock of this version, and the one that versions
# up to 1.2 kept in the module folder.
n=0
while { [ -d "$ZTROOT/.busy" ] || [ -d "$LIVE/.busy" ]; } && [ "$n" -lt 40 ]; do sleep 1; n=$((n + 1)); done

# Stop the old service loop. Android's shell only acts on the signal when the "sleep" it is
# waiting for ends, so that sleep is ended as well; whatever is left after a second is killed.
for p in $(pgrep -f "$ID/service[.]sh"); do
    kill "$p" 2>/dev/null
    for c in $(pgrep -P "$p"); do kill "$c" 2>/dev/null; done
done
sleep 1
for p in $(pgrep -f "$ID/service[.]sh"); do kill -9 "$p" 2>/dev/null; done

# The daemon keeps running across the swap unless its binary changed.
daemon="daemon kept running"
if [ "$(sha256sum < "$LIVE/bin/zerotier-one" 2>/dev/null)" != "$(sha256sum < "$NEW/bin/zerotier-one")" ]; then
    daemon="daemon restarted"
    pid=""
    [ -f "$ZTROOT/home/zerotier-one.pid" ] && pid=$(tr -cd '0-9' < "$ZTROOT/home/zerotier-one.pid")
    if [ -n "$pid" ] && grep -q zerotier-one "/proc/$pid/cmdline" 2>/dev/null; then
        kill "$pid" 2>/dev/null
        n=0
        while [ -d "/proc/$pid" ] && [ "$n" -lt 10 ]; do sleep 1; n=$((n + 1)); done
        [ -d "/proc/$pid" ] && kill -9 "$pid" 2>/dev/null
    fi
fi

# The swap KernelSU would do at boot. If it fails half-way, the old folder goes back and the
# update stays where it is for the next boot.
rm -rf "$OLDCOPY"
if mv "$LIVE" "$OLDCOPY" && mv "$NEW" "$LIVE"; then
    rm -rf "$OLDCOPY"
    note "$version has taken over without a reboot ($daemon)"
else
    [ -d "$LIVE" ] || mv "$OLDCOPY" "$LIVE"
    note "could not swap the folders; $version takes over at the next reboot"
fi

rm -f "$ZTROOT/.hotswap.sh"
nohup /system/bin/sh "$LIVE/service.sh" --resume > /dev/null 2>&1 < /dev/null &
