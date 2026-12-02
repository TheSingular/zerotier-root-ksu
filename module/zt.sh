#!/system/bin/sh
# zerotier-cli for the root service, e.g.:  su -c 'sh /data/adb/modules/zerotier_root/zt.sh peers'
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=.
exec "$MODDIR/bin/zerotier-one" -q -D/data/adb/zerotier-one/home "$@"
