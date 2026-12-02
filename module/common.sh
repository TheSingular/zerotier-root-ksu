#!/system/bin/sh
# ZeroTier Root Service - functions shared by the module's scripts. Sourced, never run; the
# script that sources it sets MODDIR first.
#
# Everything that has to survive a module update lives outside the module folder:
#   /data/adb/zerotier-one/home/              the daemon's folder: identity, networks, local.conf
#   /data/adb/zerotier-one/settings           "key=value" lines, see setting()
#   /data/adb/zerotier-one/adb_allow          devices that may use adb: "<node ID> <name, base64>"
#   /data/adb/zerotier-one/zerotier_root.log  the log (also in logcat, tag ZeroTierRoot)

# ZT_ROOT_DIR is for tests only: it points the scripts at a scratch copy of that folder.
ZTROOT=${ZT_ROOT_DIR:-/data/adb/zerotier-one}
ZTHOME=$ZTROOT/home
SETTINGS=$ZTROOT/settings
ALLOW=$ZTROOT/adb_allow
LOG=$ZTROOT/zerotier_root.log
LOCK=$ZTROOT/.busy
APPLIED=$ZTROOT/.adb_port_applied
BIN=$MODDIR/bin/zerotier-one

PREF=9000          # priority of the routing rules; Android's VPN rules start at 12000
CHAIN=ZT_ADB       # firewall chain that guards the adb port
SETTLE=20          # seconds between checks during the first minutes after a start

# Android's tools by full path: KernelSU runs module scripts in BusyBox, whose applets of the
# same names behave differently. -w: wait for the firewall lock instead of failing while the
# system itself is changing rules.
IP=/system/bin/ip
IPT="/system/bin/iptables -w 5"
IP6T="/system/bin/ip6tables -w 5"
IPTR="/system/bin/iptables-restore -w 5"
IP6TR="/system/bin/ip6tables-restore -w 5"
GETPROP=/system/bin/getprop
SETPROP=/system/bin/setprop
SETTINGS_CMD=/system/bin/settings

VERBOSE=0
LASTSTATE=""
RESTART_ADBD=0
OFFLINE_RUNS=0

# ---- Log ---------------------------------------------------------------------------------

say() {
    if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 65536 ]; then
        tail -n 200 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"
    /system/bin/log -t ZeroTierRoot "$*"
    if [ "$VERBOSE" = 1 ]; then echo "$*"; fi
}

module_version() {
    sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null | head -n 1
}

# ---- Settings ----------------------------------------------------------------------------

# Prints the value of setting $1. A missing or impossible value gives the default.
#   mode        on | off         the service as a whole                          default on
#   boot        on | off         start with the phone                            default on
#   adb_port    1024-65535       TCP port for adb over ZeroTier; empty = off     default empty
#   adb_from    listed | all     who may use that port: the devices in adb_allow,
#                                or every member of the joined networks          default listed
#   use_mobile  on | off         ZeroTier may use mobile data                    default on
#   use_wifi    on | off         ZeroTier may use Wi-Fi                          default on
#   use_ipv6    on | off         ZeroTier may use IPv6 as transport              default on
#   tcp_relay   on | off         fall back to a TCP relay when UDP is blocked    default on
#   interval    60 | 180 | 600   seconds between the service's checks            default 180
setting() {
    v=$(sed -n "s/^$1=//p" "$SETTINGS" 2>/dev/null | tail -n 1 | tr -d ' \r')
    case "$1" in
        mode | boot | use_mobile | use_wifi | use_ipv6 | tcp_relay)
            case "$v" in on | off) ;; *) v=on ;; esac
            ;;
        adb_from)
            case "$v" in listed | all) ;; *) v=listed ;; esac
            ;;
        adb_port)
            case "$v" in *[!0-9]*) v="" ;; esac
            if [ -n "$v" ]; then
                if [ "${#v}" -gt 5 ] || [ "$v" -lt 1024 ] || [ "$v" -gt 65535 ]; then v=""; fi
            fi
            ;;
        interval)
            case "$v" in 60 | 180 | 600) ;; *) v=180 ;; esac
            ;;
        *)
            v=""
            ;;
    esac
    echo "$v"
}

# Stores value $2 for setting $1. The caller has checked the value.
set_setting() {
    mkdir -p "$ZTROOT"
    {
        grep -v "^$1=" "$SETTINGS" 2>/dev/null
        echo "$1=$2"
    } > "$SETTINGS.new" && mv "$SETTINGS.new" "$SETTINGS"
    chmod 600 "$SETTINGS"
}

# Creates the settings on first use. Versions 1.0 to 1.2 kept the files "mode" and "adb_port"
# in the module folder ($1, may be empty). Their values are taken over; an adb port that was
# open then stays open to every member, as it was. A new installation starts with adb off.
init_settings() {
    mkdir -p "$ZTHOME"
    if [ ! -f "$SETTINGS" ]; then
        : > "$SETTINGS"
        if [ -n "$1" ] && [ -f "$1/mode" ]; then
            if [ "$(tr -d ' \r\n' < "$1/mode")" = off ]; then set_setting mode off; fi
            old_port=""
            [ -f "$1/adb_port" ] && old_port=$(tr -cd '0-9' < "$1/adb_port")
            if [ -n "$old_port" ]; then
                set_setting adb_port "$old_port"
                set_setting adb_from all
            fi
            [ -f "$1/.adb_port_applied" ] && cp "$1/.adb_port_applied" "$APPLIED"
            [ -f "$1/zerotier_root.log" ] && cat "$1/zerotier_root.log" >> "$LOG"
        fi
    fi
    chown 0:0 "$ZTROOT" "$ZTHOME" "$SETTINGS"
    chmod 700 "$ZTROOT" "$ZTHOME"
    chmod 600 "$SETTINGS"
}

# ---- The daemon --------------------------------------------------------------------------

cli() {
    "$BIN" -q "-D$ZTHOME" "$@"
}

zt_pid() {
    pid=""
    [ -f "$ZTHOME/zerotier-one.pid" ] && pid=$(tr -cd '0-9' < "$ZTHOME/zerotier-one.pid")
    if [ -n "$pid" ] && grep -q zerotier-one "/proc/$pid/cmdline" 2>/dev/null; then echo "$pid"; fi
}

# Writes the daemon's local.conf from the settings. The daemon notices a change within ten
# seconds and re-binds its sockets; it does not have to restart for this.
write_conf() {
    # By default only interfaces that are virtual by nature are excluded. Never exclude a
    # mobile interface by its number: the modem hands the numbers out per connection, so
    # mobile internet and VoLTE swap them between boots. Whole families are fine.
    black='"dummy", "ifb", "sit", "ip6tnl", "ip_vti", "ip6_vti"'
    if [ "$(setting use_mobile)" = off ]; then
        black="$black, \"ccmni\", \"rmnet\", \"wwan\", \"pdp\", \"seth\", \"v4-ccmni\", \"v4-rmnet\", \"v4-wwan\""
    fi
    if [ "$(setting use_wifi)" = off ]; then
        black="$black, \"wlan\", \"v4-wlan\""
    fi
    relay=true
    [ "$(setting tcp_relay)" = off ] && relay=false
    physical=""
    if [ "$(setting use_ipv6)" = off ]; then
        # The daemon ignores a /0 entry, so the IPv6 space is named as its two halves.
        physical=',
  "physical": {
    "::/1": { "blacklist": true },
    "8000::/1": { "blacklist": true }
  }'
    fi
    conf=$(printf '{\n  "settings": {\n    "primaryPort": 9993,\n    "allowSecondaryPort": false,\n    "portMappingEnabled": false,\n    "softwareUpdate": "disable",\n    "allowTcpFallbackRelay": %s,\n    "interfacePrefixBlacklist": [%s]\n  }%s\n}' \
        "$relay" "$black" "$physical")
    [ "$conf" = "$(cat "$ZTHOME/local.conf" 2>/dev/null)" ] && return 0
    printf '%s\n' "$conf" > "$ZTHOME/local.conf.new" || return 1
    chmod 600 "$ZTHOME/local.conf.new"
    mv "$ZTHOME/local.conf.new" "$ZTHOME/local.conf"
    say "daemon settings written: mobile=$(setting use_mobile) wifi=$(setting use_wifi) ipv6=$(setting use_ipv6) tcp_relay=$(setting tcp_relay)"
}

start_zt() {
    [ -n "$(zt_pid)" ] && return 0
    if [ ! -x "$BIN" ]; then say "no daemon binary at $BIN"; return 1; fi
    if [ ! -f "$ZTHOME/identity.secret" ]; then
        say "no identity in $ZTHOME yet; the daemon creates a new one, which the network owner must authorise"
    fi
    "$BIN" -U -d "$ZTHOME" > /dev/null 2>&1
    n=0
    while [ -z "$(zt_pid)" ] && [ "$n" -lt 10 ]; do sleep 1; n=$((n + 1)); done
    started=$(zt_pid)
    if [ -z "$started" ]; then say "daemon did not start"; return 1; fi
    # Android ends all processes of a control group together: adbd's when it restarts, an
    # app's when the app goes away. The daemon moves to the root group, so that it outlives
    # whatever started it (an adb shell, the manager app).
    if [ -w /sys/fs/cgroup/cgroup.procs ]; then echo "$started" > /sys/fs/cgroup/cgroup.procs; fi
    say "daemon started (pid $started)"
}

stop_zt() {
    pid=$(zt_pid)
    [ -z "$pid" ] && return 0
    kill "$pid" 2>/dev/null
    n=0
    while [ -d "/proc/$pid" ] && [ "$n" -lt 10 ]; do sleep 1; n=$((n + 1)); done
    [ -d "/proc/$pid" ] && kill -9 "$pid" 2>/dev/null
    say "daemon stopped"
}

# Whether the daemon reaches ZeroTier's root servers: online, tunneled (through a TCP relay)
# or offline; none when it is not running.
zt_link() {
    if [ -z "$(zt_pid)" ]; then echo none; return 0; fi
    case "$(cli info 2>/dev/null)" in
        *" ONLINE"*) echo online ;;
        *" TUNNELED"*) echo tunneled ;;
        *) echo offline ;;
    esac
}

# For the log when the daemon stays offline: the interfaces it has a socket on, and the
# interface of the network Android itself uses. If the second is missing from the first, the
# daemon is not using the connection that works.
log_offline() {
    listening=$(/system/bin/netstat -lnuW 2>/dev/null \
        | awk '$4 ~ /:9993$/ { sub(/:9993$/, "", $4); print $4 }' \
        | while read -r a; do
            $IP -o addr show | awk -v a="$a" 'index($4, a "/") == 1 { print $2; exit }'
        done | sort -u | tr '\n' ' ')
    default=$($IP rule show 2>/dev/null | awk '/fwmark 0x0\/0xffff iif lo lookup/ { print $NF; exit }')
    say "still offline: the daemon listens on [${listening% }], Android's default network is [${default:-none}]"
}

# ---- Routing rules -----------------------------------------------------------------------

# Routes that reach a ZeroTier network, as "destination table" lines. $1 = -4 or -6.
# Android keeps IPv4 routes of an unmanaged interface in the main table but puts IPv6 ones into
# a table of the interface's own (1000 + interface index), so the table is read per route.
# The fe80 link-local route is left out: it is not a ZeroTier network. Default routes are left
# out as well: sending everything through ZeroTier is not what this module does.
zt_routes() {
    $IP "$1" route show table all 2>/dev/null | awk '
        $1 == "local" || $1 == "broadcast" || $1 == "multicast" || $1 == "anycast" { next }
        $1 == "unreachable" || $1 == "default" || $1 ~ /^fe80:/ { next }
        $1 == "0.0.0.0/1" || $1 == "128.0.0.0/1" || $1 == "::/1" || $1 == "8000::/1" { next }
        {
            dev = ""; table = "main"
            for (i = 2; i <= NF; i++) {
                if ($i == "dev") dev = $(i + 1)
                if ($i == "table") table = $(i + 1)
            }
            if (dev ~ /^zt/ && table != "local") print $1, table
        }' | sort -u
}

# The routing rules this module has in place, in the same "destination table" form.
rule_routes() {
    $IP "$1" rule show 2>/dev/null | awk -v p="$PREF:" '
        $1 == p {
            dst = ""; table = ""
            for (i = 2; i <= NF; i++) {
                if ($i == "to") dst = $(i + 1)
                if ($i == "lookup") table = $(i + 1)
            }
            if (dst != "" && table != "") print dst, table
        }' | sort -u
}

# Makes the routing rules match the given list. $1 = -4 or -6, $2 = wanted "destination table" lines.
sync_rules() {
    have=$(rule_routes "$1")
    echo "$2" | while read -r dst table; do
        [ -z "$dst" ] && continue
        echo "$have" | grep -q -x -F "$dst $table" && continue
        $IP "$1" rule add to "$dst" lookup "$table" pref "$PREF" && say "routing rule added for $dst (table $table)"
    done
    echo "$have" | while read -r dst table; do
        [ -z "$dst" ] && continue
        echo "$2" | grep -q -x -F "$dst $table" && continue
        $IP "$1" rule del to "$dst" lookup "$table" pref "$PREF" && say "routing rule removed for $dst (table $table)"
    done
}

# ---- adb over ZeroTier -------------------------------------------------------------------

hex_at() {
    echo $((0x$(echo "$1" | cut -c"$2")))
}

# The MAC address a node has on a network (node/MAC.hpp in ZeroTier's source). Inside a
# network the MAC identifies the device: ZeroTier does not let a member send with another
# member's MAC, which it does not promise for IP addresses.
# $1 = network ID (16 hex digits), $2 = node ID (10 hex digits).
zt_mac() {
    first=$(( ($(hex_at "$1" 15-16) & 0xfe) | 0x02 ))
    [ "$first" = 82 ] && first=50
    printf '%02x:%02x:%02x:%02x:%02x:%02x\n' "$first" \
        $(( $(hex_at "$2" 1-2) ^ $(hex_at "$1" 13-14) )) \
        $(( $(hex_at "$2" 3-4) ^ $(hex_at "$1" 11-12) )) \
        $(( $(hex_at "$2" 5-6) ^ $(hex_at "$1" 9-10) )) \
        $(( $(hex_at "$2" 7-8) ^ $(hex_at "$1" 7-8) )) \
        $(( $(hex_at "$2" 9-10) ^ $(hex_at "$1" 5-6) ))
}

# The joined networks' IDs.
zt_networks() {
    cli listnetworks 2>/dev/null | awk '$1 == "200" && length($3) == 16 && $3 ~ /^[0-9a-f]+$/ { print $3 }'
}

# Firewall matches, one per line, for the devices that may use adb.
# $1 = the joined networks' address ranges of one address family.
adb_matches() {
    if [ "$(setting adb_from)" = all ]; then
        for src in $1; do echo "-s $src -i zt+"; done
        return 0
    fi
    [ -f "$ALLOW" ] || return 0
    for net in $(zt_networks); do
        while read -r node _; do
            case "$node" in "" | *[!0-9a-f]*) continue ;; esac
            [ "${#node}" -eq 10 ] || continue
            echo "-i zt+ -m mac --mac-source $(zt_mac "$net" "$node")"
        done < "$ALLOW"
    done | sort -u
}

# Guards adb's TCP ports with a firewall chain: loopback passes, the given matches pass,
# everything else is dropped. Returns 1 when the guard is not verifiably in place.
# $1 = iptables command, $2 = its restore command, $3 = ports (empty = remove the guard),
# $4 = matches, one per line.
sync_guard() {
    ipt=$1
    name=${ipt%% *}
    name=${name##*/}
    ports=$3
    jumps=$($ipt -S INPUT 2>/dev/null | grep -- "-j $CHAIN\$")
    if [ -z "$ports" ]; then
        if $ipt -S "$CHAIN" > /dev/null 2>&1; then
            echo "$jumps" | while read -r _ rest; do
                # shellcheck disable=SC2086
                [ -n "$rest" ] && $ipt -D $rest
            done
            $ipt -F "$CHAIN"
            $ipt -X "$CHAIN"
            say "adb guard removed ($name)"
        fi
        return 0
    fi
    rules="-A $CHAIN -i lo -j RETURN"
    oldifs=$IFS
    IFS='
'
    for match in $4; do
        rules="$rules
-A $CHAIN $match -j RETURN"
    done
    IFS=$oldifs
    rules="$rules
-A $CHAIN -j DROP"
    if [ "$($ipt -S "$CHAIN" 2>/dev/null)" != "-N $CHAIN
$rules" ]; then
        # One transaction, so the chain is never empty while a port is open.
        printf '*filter\n:%s - [0:0]\n%s\nCOMMIT\n' "$CHAIN" "$rules" | $2 --noflush
        if [ "$($ipt -S "$CHAIN" 2>/dev/null)" != "-N $CHAIN
$rules" ]; then
            say "adb guard could not be set ($name)"
            return 1
        fi
        say "adb guard set ($name): $(echo "$rules" | grep -c -- '-j RETURN$') rules let traffic in"
    fi
    for p in $ports; do
        echo "$jumps" | grep -q -x -F -- "-A INPUT -p tcp -m tcp --dport $p -j $CHAIN" && continue
        $ipt -I INPUT 1 -p tcp --dport "$p" -j "$CHAIN" && say "adb guard covers port $p ($name)"
    done
    echo "$jumps" | while read -r _ rest; do
        [ -z "$rest" ] && continue
        keep=0
        for p in $ports; do
            [ "$rest" = "INPUT -p tcp -m tcp --dport $p -j $CHAIN" ] && keep=1
        done
        # shellcheck disable=SC2086
        [ "$keep" = 1 ] || $ipt -D $rest
    done
    for p in $ports; do
        if ! $ipt -C INPUT -p tcp --dport "$p" -j "$CHAIN" 2>/dev/null; then
            say "adb guard is not in the path of port $p ($name)"
            return 1
        fi
    done
    return 0
}

# Makes adbd listen on the port, or stop listening on a port this module opened earlier.
# adbd reads the property when it starts. The restart itself waits for the end of the run
# (locked_run), because it also ends a run that was started from an adb shell.
sync_adb() {
    port=$1
    cur=$($GETPROP service.adb.tcp.port)
    if [ -n "$port" ]; then
        echo "$port" > "$APPLIED"
        [ "$cur" = "$port" ] && return 0
        $SETPROP service.adb.tcp.port "$port"
        say "adb TCP port set to $port"
    else
        [ -f "$APPLIED" ] || return 0
        rm -f "$APPLIED"
        [ -z "$cur" ] && return 0
        $SETPROP service.adb.tcp.port ""
        say "adb TCP port closed"
    fi
    if [ "$($SETTINGS_CMD get global adb_enabled 2>/dev/null)" = "1" ]; then RESTART_ADBD=1; fi
}

# ---- One run: make the system match the settings -----------------------------------------

apply() {
    mode=$(setting mode)
    port=""
    r4=""
    r6=""
    if [ "$mode" = on ]; then
        write_conf
        start_zt
        port=$(setting adb_port)
        r4=$(zt_routes -4)
        r6=$(zt_routes -6)
    else
        stop_zt
    fi
    sync_rules -4 "$r4"
    sync_rules -6 "$r6"
    p4=$(echo "$r4" | awk '{ print $1 }')
    p6=$(echo "$r6" | awk '{ print $1 }')
    # Until adbd restarts at the end of this run it listens on the port this module gave it
    # earlier; afterwards on the port wanted now. Both are guarded before anything changes.
    # A port that is no longer used loses its guard in the next run, when adbd has restarted.
    old=""
    [ -f "$APPLIED" ] && old=$($GETPROP service.adb.tcp.port | tr -cd '0-9')
    guarded=$(printf '%s\n%s\n' "$old" "$port" | grep . | sort -u | tr '\n' ' ')
    m4=""
    m6=""
    who=""
    if [ -n "$port" ]; then
        m4=$(adb_matches "$p4")
        m6=$(adb_matches "$p6")
        who=" adb_from=$(setting adb_from)"
    fi
    if sync_guard "$IPT" "$IPTR" "$guarded" "$m4" && sync_guard "$IP6T" "$IP6TR" "$guarded" "$m6"; then
        sync_adb "$port"
    else
        # No guard, no port.
        sync_adb ""
        port=""
        who=" (blocked: no firewall guard)"
    fi
    link=$(zt_link)
    state="mode=$mode daemon=$([ -n "$(zt_pid)" ] && echo up || echo down) link=$link zt_routes=$(printf '%s\n%s\n' "$r4" "$r6" | grep -c .) adb_port=${port:-none}$who"
    if [ "$state" != "$LASTSTATE" ]; then
        say "$state"
    elif [ "$VERBOSE" = 1 ]; then
        echo "$state"
    fi
    LASTSTATE=$state
    # A daemon that has just started is offline for a few seconds. Offline on the third run
    # in a row is worth an explanation in the log.
    if [ "$link" = offline ]; then OFFLINE_RUNS=$((OFFLINE_RUNS + 1)); else OFFLINE_RUNS=0; fi
    if [ "$OFFLINE_RUNS" = 3 ]; then log_offline; fi
}

# Stops the daemon and brings everything up again.
restart() {
    stop_zt
    apply
}

# Runs "apply" or "restart", one run at a time. $1 = seconds to wait for a run that is in
# progress, $2 = what to run. Returns 1 when the other run did not finish in time and 2 when
# the lock cannot be created at all.
locked_run() {
    waited=0
    misses=0
    while ! mkdir "$LOCK" 2>/dev/null; do
        if [ ! -d "$LOCK" ]; then
            misses=$((misses + 1))
            [ "$misses" -ge 3 ] && return 2
            continue
        fi
        # A lock older than two minutes is left over from an interrupted run.
        if [ -n "$(find "$LOCK" -maxdepth 0 -mmin +2 2>/dev/null)" ]; then
            rmdir "$LOCK" 2>/dev/null && continue
        fi
        [ "$waited" -ge "$1" ] && return 1
        sleep 1
        waited=$((waited + 1))
    done
    RESTART_ADBD=0
    "$2"
    rmdir "$LOCK" 2>/dev/null
    if [ "$RESTART_ADBD" = 1 ]; then $SETPROP ctl.restart adbd; fi
    return 0
}
