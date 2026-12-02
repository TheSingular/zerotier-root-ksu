#!/system/bin/sh
# ZeroTier Root Service
#
# Runs ZeroTier's own daemon (zerotier-one, built from the official source, see
# bin/BUILD-INFO.txt) as a root background service instead of the ZeroTier app. The app needs
# Android's single VPN slot; this daemon brings up its own network interface and leaves the
# slot to another VPN.
#
# What a run does (at boot, then every few minutes, and whenever a setting changes):
#   1. writes the daemon's local.conf from the settings and starts the daemon, whose folder is
#      /data/adb/zerotier-one/home (identity, joined networks);
#   2. adds a routing rule for every network the daemon has joined. Android only consults its
#      own per-network routing tables, so without a rule nothing would use the ZeroTier
#      interface. The rule sits before the VPN rules, so ZeroTier addresses are reached
#      directly even while a VPN app is connected;
#   3. if adb over ZeroTier is switched on (it is off unless you switch it on): makes adbd
#      listen on the chosen TCP port and limits the port with a firewall chain to connections
#      that arrive on the ZeroTier interface from the devices you allowed. adb's own key check
#      still applies on top of that. Without the firewall chain the port is not opened.
#
# The daemon's own traffic does not go through the VPN app: ZeroTier binds its sockets to the
# real network interfaces and ignores interfaces named tun*, and Android lets root sockets
# that are bound to an interface use that interface's routing table.
#
# Settings, log and identity live in /data/adb/zerotier-one (see common.sh); the module's
# WebUI changes the settings.
#
#   service.sh             the service loop (KernelSU starts it at boot)
#   service.sh --resume    the same loop, started by hotswap.sh after an update
#   service.sh --once      one run now
#   service.sh --restart   stop the daemon, then one run
#
# Do not run the ZeroTier app while this service is on: both would use the same identity.

MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=.
. "$MODDIR/common.sh"

case "$1" in
    --once | --restart)
        VERBOSE=1
        init_settings ""
        # The state line goes to the log only when it differs from the last one logged.
        LASTSTATE=$(grep -o 'mode=.*' "$LOG" 2>/dev/null | tail -n 1)
        if [ "$1" = --restart ]; then locked_run 30 restart; else locked_run 30 apply; fi
        case $? in
            1) echo "Another run is still in progress. Try again in a moment." >&2; exit 1 ;;
            2) echo "Cannot write to $ZTROOT." >&2; exit 1 ;;
        esac
        exit 0
        ;;
esac

while [ "$($GETPROP sys.boot_completed)" != "1" ]; do sleep 2; done
init_settings ""
if [ "$1" = --resume ]; then
    say "service starting after an update ($(module_version))"
else
    rmdir "$LOCK" 2>/dev/null
    say "boot: service starting ($(module_version))"
    if [ "$(setting boot)" = off ] && [ "$(setting mode)" = on ]; then
        set_setting mode off
        say "start with the phone is switched off: the service stays off until you switch it on"
    fi
fi
runs=0
while true; do
    locked_run 0 apply
    runs=$((runs + 1))
    # The interface and its addresses appear a few seconds after the daemon starts.
    if [ "$runs" -le 9 ]; then sleep "$SETTLE"; else sleep "$(setting interval)"; fi
done
