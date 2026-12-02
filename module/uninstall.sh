#!/system/bin/sh
# ZeroTier Root Service - runs when the module is removed. Routing rules, the firewall chain
# and the adb port do not survive a reboot by themselves, so there is usually nothing left to
# undo; this covers a removal without one.
# Identity, settings and log stay in /data/adb/zerotier-one. Delete that folder by hand to
# forget them.
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=.
. "$MODDIR/common.sh"

# The service loop; kill -9 because Android's shell puts off any other signal until the
# "sleep" it is waiting for ends.
for p in $(pgrep -f "zerotier_root/service[.]sh" 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
stop_zt
sync_rules -4 ""
sync_rules -6 ""
sync_adb ""
sync_guard "$IPT" "$IPTR" "" ""
sync_guard "$IP6T" "$IP6TR" "" ""
if [ "$RESTART_ADBD" = 1 ]; then $SETPROP ctl.restart adbd; fi
