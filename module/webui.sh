#!/system/bin/sh
# ZeroTier Root Service - backend of the WebUI (webroot/index.html).
#
#   webui.sh status                          the whole state as one line of JSON
#   webui.sh mode on|off                     switch the service
#   webui.sh set <setting> <value>           boot, use_mobile, use_wifi, use_ipv6, tcp_relay: on|off
#                                            interval: 60|180|600   adb_from: listed|all
#   webui.sh adb <port>|off                  1024-65535, or off to leave adb alone
#   webui.sh allow <node ID> [name, base64]  let a device use adb (also renames it)
#   webui.sh deny <node ID>                  take a device off that list
#   webui.sh join <network ID>               16 hex digits
#   webui.sh leave <network ID>
#   webui.sh net <network ID> managed|global on|off
#   webui.sh apply                           one run of the service now
#   webui.sh restart                         restart the daemon
#
# Every argument is checked here before it is used, so the page can pass on what was typed.

MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=.
. "$MODDIR/common.sh"

fail() {
    echo "$*" >&2
    exit 2
}

[ -f "$SETTINGS" ] || init_settings ""

# Prints zerotier-cli's JSON answer for $1 on one line, or $2 when the daemon does not answer
# with JSON. Line breaks only occur between JSON tokens, so removing them changes nothing.
zt_json() {
    out=$(cli -j "$1" 2>/dev/null | tr -d '\r\n')
    case "$out" in
        "{"* | "["*) printf '%s' "$out" ;;
        *) printf '%s' "$2" ;;
    esac
}

b64() {
    base64 | tr -d '\r\n'
}

check_network() {
    case "$1" in
        "" | *[!0-9a-f]*) fail "A network ID is 16 characters, 0-9 and a-f." ;;
    esac
    [ "${#1}" -eq 16 ] || fail "A network ID is 16 characters, 0-9 and a-f."
}

check_node() {
    case "$1" in
        "" | *[!0-9a-f]*) fail "A device ID is 10 characters, 0-9 and a-f." ;;
    esac
    [ "${#1}" -eq 10 ] || fail "A device ID is 10 characters, 0-9 and a-f."
}

check_onoff() {
    case "$1" in on | off) ;; *) fail "The value is on or off." ;; esac
}

# The devices that may use adb, as JSON objects. Names are kept base64-encoded throughout.
allow_json() {
    sep=""
    [ -f "$ALLOW" ] || return 0
    while read -r node name; do
        case "$node" in "" | *[!0-9a-f]*) continue ;; esac
        [ "${#node}" -eq 10 ] || continue
        case "$name" in *[!A-Za-z0-9+/=]*) name="" ;; esac
        printf '%s{"id":"%s","name":"%s"}' "$sep" "$node" "$name"
        sep=","
    done < "$ALLOW"
}

# IPv4 neighbours seen on ZeroTier interfaces, as ["address","mac"] pairs: they tell which
# address a device ID goes with.
neigh_json() {
    $IP -4 neigh show 2>/dev/null | awk '
        $2 == "dev" && $3 ~ /^zt/ && $4 == "lladdr" && $5 ~ /^[0-9a-f:]+$/ && $1 ~ /^[0-9.]+$/ {
            printf "%s[\"%s\",\"%s\"]", sep, $1, $5
            sep = ","
        }'
}

status() {
    pid=$(zt_pid)
    daemon=false
    [ -n "$pid" ] && daemon=true
    printf '{"mode":"%s","boot":"%s","adbPort":"%s","adbFrom":"%s","adbProp":"%s","adbd":"%s",' \
        "$(setting mode)" "$(setting boot)" "$(setting adb_port)" "$(setting adb_from)" \
        "$($GETPROP service.adb.tcp.port | tr -cd '0-9')" "$($GETPROP init.svc.adbd | tr -cd 'a-z')"
    printf '"useMobile":"%s","useWifi":"%s","useIpv6":"%s","tcpRelay":"%s","interval":"%s","daemon":%s,' \
        "$(setting use_mobile)" "$(setting use_wifi)" "$(setting use_ipv6)" "$(setting tcp_relay)" \
        "$(setting interval)" "$daemon"
    printf '"allow":[%s],"neigh":[%s],' "$(allow_json)" "$(neigh_json)"
    if [ "$daemon" = true ]; then
        printf '"info":%s,"networks":%s,"peers":%s,' \
            "$(zt_json info null)" "$(zt_json listnetworks '[]')" "$(zt_json peers '[]')"
    else
        printf '"info":null,"networks":[],"peers":[],'
    fi
    printf '"module":"%s","build":"%s","log":"%s"}\n' \
        "$(module_version | b64)" \
        "$(head -n 1 "$MODDIR/bin/BUILD-INFO.txt" 2>/dev/null | b64)" \
        "$(tail -n 40 "$LOG" 2>/dev/null | b64)"
}

run_service() {
    sh "$MODDIR/service.sh" "$1"
}

note() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') webui: $*" >> "$LOG"
}

case "$1" in
    status)
        status
        ;;
    mode)
        check_onoff "$2"
        set_setting mode "$2"
        note "mode -> $2"
        run_service --once || exit 1
        # On: the interface and its addresses take a few seconds; the second pass adds the
        # routing rules and the adb guard for them. Off: the second pass removes the guard of
        # the adb port, once adbd has restarted without it.
        if [ "$2" = on ]; then sleep 6; else sleep 2; fi
        run_service --once
        ;;
    set)
        case "$2" in
            boot | use_mobile | use_wifi | use_ipv6 | tcp_relay) check_onoff "$3" ;;
            interval) case "$3" in 60 | 180 | 600) ;; *) fail "The interval is 60, 180 or 600 seconds." ;; esac ;;
            adb_from) case "$3" in listed | all) ;; *) fail "adb_from is listed or all." ;; esac ;;
            *) fail "Unknown setting." ;;
        esac
        set_setting "$2" "$3"
        note "$2 -> $3"
        run_service --once
        ;;
    adb)
        case "$2" in
            off)
                port=""
                ;;
            "" | *[!0-9]*)
                fail "The port is a number from 1024 to 65535."
                ;;
            *)
                if [ "${#2}" -gt 5 ] || [ "$2" -lt 1024 ] || [ "$2" -gt 65535 ]; then
                    fail "The port is a number from 1024 to 65535."
                fi
                port=$2
                ;;
        esac
        set_setting adb_port "$port"
        note "adb port -> $2"
        run_service --once || exit 1
        # The second pass removes the guard of the port that is no longer used.
        sleep 2
        run_service --once
        ;;
    allow | deny)
        check_node "$2"
        name=""
        if [ "$1" = allow ]; then
            name=$3
            case "$name" in *[!A-Za-z0-9+/=]*) fail "The name is not valid." ;; esac
            [ "${#name}" -le 88 ] || fail "The name is too long."
        fi
        {
            [ -f "$ALLOW" ] && awk -v id="$2" '$1 != id' "$ALLOW"
            if [ "$1" = allow ]; then echo "$2 $name"; fi
        } > "$ALLOW.new" && mv "$ALLOW.new" "$ALLOW"
        chmod 600 "$ALLOW"
        note "adb: $1 $2"
        run_service --once
        ;;
    join)
        check_network "$2"
        cli join "$2" > /dev/null || fail "The ZeroTier daemon did not accept the request."
        note "joined $2"
        sleep 5
        run_service --once
        ;;
    leave)
        check_network "$2"
        cli leave "$2" > /dev/null || fail "The ZeroTier daemon did not accept the request."
        note "left $2"
        sleep 1
        run_service --once
        ;;
    net)
        check_network "$2"
        case "$3" in
            managed) key=allowManaged ;;
            global) key=allowGlobal ;;
            *) fail "The network setting is managed or global." ;;
        esac
        check_onoff "$4"
        value=0
        [ "$4" = on ] && value=1
        cli set "$2" "$key=$value" > /dev/null || fail "The ZeroTier daemon did not accept the request."
        note "network $2: $key=$value"
        sleep 2
        run_service --once
        ;;
    apply)
        run_service --once
        ;;
    restart)
        note "restart"
        run_service --restart || exit 1
        sleep 6
        run_service --once
        ;;
    *)
        fail "usage: webui.sh status | mode | set | adb | allow | deny | join | leave | net | apply | restart"
        ;;
esac
