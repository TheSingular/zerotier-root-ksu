#!/system/bin/sh
# ZeroTier Root Service - install-time checks and first setup. KernelSU's installer runs this
# with the unpacked module in $MODPATH.
APP=/data/data/com.zerotier.one/files
LIVE=/data/adb/modules/zerotier_root

[ "$ARCH" = "arm64" ] || abort "! This build of zerotier-one is for arm64 only (found: $ARCH)"
[ -e /dev/net/tun ] || [ -e /dev/tun ] || abort "! No TUN device on this kernel"

set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/bin/zerotier-one" 0 0 0755
for f in service.sh action.sh uninstall.sh zt.sh webui.sh hotswap.sh; do set_perm "$MODPATH/$f" 0 0 0755; done

# Waits up to $1 seconds for a volume key. Volume up answers yes (returns 0); volume down or
# no key at all answers no (returns 1). The installer has no other way to ask a question.
ask_volume() {
    asked=0
    while [ "$asked" -lt "$1" ]; do
        # One second of everything the input devices report; a key press cannot fall between
        # two readings this way. The inner brackets keep the shell's "Terminated" quiet.
        key=$( (timeout 1 /system/bin/getevent -lq) 2>/dev/null | grep -m 1 -o -E 'KEY_VOLUME(UP|DOWN)')
        case "$key" in
            KEY_VOLUMEUP) return 0 ;;
            KEY_VOLUMEDOWN) return 1 ;;
        esac
        asked=$((asked + 1))
    done
    return 1
}

# In a subshell, so that the module's own names do not get in the installer's way.
(
    MODDIR=$MODPATH
    . "$MODPATH/common.sh"

    # Settings live outside the module folder. On first use they are created; the ones that
    # versions 1.0 to 1.2 kept in the module folder are taken over.
    first_time=no
    if [ ! -f "$SETTINGS" ] && [ ! -f "$LIVE/mode" ]; then first_time=yes; fi
    init_settings "$LIVE"

    # adb over ZeroTier is opt-in. A first installation asks; an update keeps what was set.
    if [ "$first_time" = yes ]; then
        ui_print "- adb over ZeroTier: reach this phone with adb through your ZeroTier"
        ui_print "  network, from the devices you choose in the WebUI. It is off unless"
        ui_print "  you want it. Press a key now:"
        ui_print "    Volume up   = switch it on (port 5555)"
        ui_print "    Volume down = leave it off"
        ui_print "  No key within 20 seconds leaves it off."
        if ask_volume 20; then
            set_setting adb_port 5555
            ui_print "- adb over ZeroTier: ON. Nobody gets through until you allow a device in the WebUI."
        else
            ui_print "- adb over ZeroTier: off"
        fi
    fi

    if [ ! -f "$ZTHOME/identity.secret" ] && [ -f "$APP/identity.secret" ]; then
        ui_print "- Taking over the identity and networks of the ZeroTier app"
        cp "$APP/identity.public" "$APP/identity.secret" "$ZTHOME/"
        if [ -d "$APP/networks.d" ]; then
            mkdir -p "$ZTHOME/networks.d"
            cp "$APP"/networks.d/*.conf "$ZTHOME/networks.d/" 2>/dev/null
        fi
    fi
    chown -R 0:0 "$ZTROOT"
    [ -d "$ZTHOME/networks.d" ] && chmod 700 "$ZTHOME/networks.d"
    chmod 600 "$ZTHOME"/identity.secret 2>/dev/null

    ui_print "- $(head -n 1 "$MODPATH/bin/BUILD-INFO.txt")"
    if [ "$first_time" = no ]; then
        if [ -n "$(setting adb_port)" ]; then
            ui_print "- adb over ZeroTier stays on (port $(setting adb_port))"
        else
            ui_print "- adb over ZeroTier stays off"
        fi
    fi
    ui_print "- Settings: the module's WebUI in the manager's module list"
    ui_print "- Keep the ZeroTier app off while this module is on: both use the same identity"

    if [ -f "$LIVE/service.sh" ]; then
        # An earlier version is running: take over now instead of at the next reboot.
        cp "$MODPATH/hotswap.sh" "$ZTROOT/.hotswap.sh"
        nohup /system/bin/sh "$ZTROOT/.hotswap.sh" "$$" > /dev/null 2>&1 < /dev/null &
        ui_print "- The update takes over in a few seconds; no reboot is needed"
    else
        ui_print "- Reboot to start the service"
    fi
)
