#!/system/bin/sh
# ZeroTier Root Service - Action button: toggle on/off, apply at once, show the state.
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=.
. "$MODDIR/common.sh"
[ -f "$SETTINGS" ] || init_settings ""

if [ "$(setting mode)" = on ]; then next=off; else next=on; fi
set_setting mode "$next"
echo "$(date '+%Y-%m-%d %H:%M:%S') action: mode -> $next" >> "$LOG"
case "$next" in
    on)
        echo "ON: starting ZeroTier as a root service."
        echo "Keep the ZeroTier app off while this is on."
        echo
        sh "$MODDIR/service.sh" --once
        # The interface and its addresses take a few seconds; the second pass adds the
        # routing rules and the adb guard for them.
        sleep 6
        sh "$MODDIR/service.sh" --once
        echo
        cli info
        cli listnetworks
        ;;
    off)
        echo "OFF: stopping ZeroTier, removing its routing rules and closing the adb port."
        echo
        sh "$MODDIR/service.sh" --once
        # The second pass removes the guard of the adb port, once adbd has restarted without it.
        sleep 2
        sh "$MODDIR/service.sh" --once
        ;;
esac
