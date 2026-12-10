#!/system/bin/sh

MODDIR="/data/adb/modules/lf_wmc"
PROP_FILE="$MODDIR/module.prop"
BASE_DESC_EN="🛡️Manager of native Wireguard with Cloudflare WARP/WARP+ support (IPv4/IPv6)"
BASE_DESC_RU="🛡️Менеджер нативного Wireguard с поддержкой Cloudflare WARP/WARP+ (IPv4/IPv6)"
BASE_DESC_ZH="🛡️支持 Cloudflare WARP/WARP+ 的原生 Wireguard 管理器（IPv4/IPv6)"
DATA_DIR="/data/adb/wg_cf"
BIN_DIR="$DATA_DIR/bin"
CONF_FILE="$DATA_DIR/wgcf.conf"
WGCF_PROFILE="$DATA_DIR/wgcf-profile.conf"
WGCF_ACCOUNT="$DATA_DIR/wgcf-account.toml"
PID_FILE="$DATA_DIR/daemon.pid"
WATCH_PID_FILE="$DATA_DIR/watch.pid"
START_TIME_FILE="$DATA_DIR/started_at"
AUTOSTART_FILE="$DATA_DIR/autostart"
NETWATCH_FILE="$DATA_DIR/netwatch"
MANUAL_STOP_FILE="$DATA_DIR/manual_stop"
UPLINK_STATE_FILE="$DATA_DIR/uplink.state"
IP_CACHE_FILE="$DATA_DIR/public_ip.cache"
PING_CACHE_FILE="$DATA_DIR/ping.cache"
LOG_FILE="$DATA_DIR/daemon.log"
IFACE="cfwarp0"
RT_TABLE="51820"
FWMARK="51820"
WATCH_INTERVAL="15"
SLEEP_SCREEN_OFF="60"
IP_CACHE_TTL="60"
PING_CACHE_TTL="15"
DNS6_PRIMARY="2606:4700:4700::1111"

loc=$(settings get system system_locales 2>/dev/null)
[ -n "$loc" ] && [ "$loc" != "null" ] || loc=$(getprop persist.sys.locale)
[ -n "$loc" ] || loc=$(getprop ro.product.locale)

case "$loc" in
    ru*) LANG_UI=ru ;;
    zh*) LANG_UI=zh ;;
    *) LANG_UI=en ;;
esac

# m "English" "Russian" "Chinese (optional)"
m() {
    case "$LANG_UI" in
        ru) echo "$2" ;;
        zh) [ -n "$3" ] && echo "$3" || echo "$1" ;;
        *) echo "$1" ;;
    esac
}

mkdir -p "$DATA_DIR" "$BIN_DIR"
export PATH="$BIN_DIR:/data/adb/ksu/bin:/system/bin:/system/xbin:$PATH"

get_wg_bin() {
    if [ -x "$BIN_DIR/wg" ]; then
        printf "%s" "$BIN_DIR/wg"
        return 0
    fi
    if command -v wg >/dev/null 2>&1; then
        command -v wg
        return 0
    fi
    return 1
}

get_wgcf_bin() {
    if [ -x "$BIN_DIR/wgcf" ]; then
        printf "%s" "$BIN_DIR/wgcf"
        return 0
    fi
    if command -v wgcf >/dev/null 2>&1; then
        command -v wgcf
        return 0
    fi
    return 1
}

if [ ! -f "$CONF_FILE" ]; then
    cat <<'EOF' > "$CONF_FILE"
[Interface]
PrivateKey = REPLACE_WITH_YOUR_PRIVATE_KEY
Address = 172.16.0.2/32, 2606:4700:110:8000::1/128
DNS = 1.1.1.1, 1.0.0.1
MTU = 1280

[Peer]
PublicKey = bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = engage.cloudflareclient.com:2408
EOF
    chmod 0600 "$CONF_FILE"
fi

[ -f "$AUTOSTART_FILE" ] || echo "1" > "$AUTOSTART_FILE"
[ -f "$NETWATCH_FILE" ] || echo "1" > "$NETWATCH_FILE"

log_msg() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

get_bool_flag() {
    file="$1"
    val="1"
    [ -f "$file" ] && val=$(cat "$file" 2>/dev/null | tr -d '[:space:]')
    [ "$val" = "0" ] && echo "0" || echo "1"
}

get_autostart() {
    get_bool_flag "$AUTOSTART_FILE"
}

get_netwatch() {
    get_bool_flag "$NETWATCH_FILE"
}

is_manually_stopped() {
    [ -f "$MANUAL_STOP_FILE" ]
}

is_screen_interactive() {
    command -v dumpsys >/dev/null 2>&1 || return 0
    interactive=$(dumpsys power 2>/dev/null | awk -F'=' '/mInteractive=/ {print $2; exit}' | tr -d '[:space:]')
    [ "$interactive" = "false" ] && return 1
    return 0
}

get_conf_endpoint_raw() {
    awk -F'=' '/^Endpoint/ {gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}' "$CONF_FILE" 2>/dev/null
}

get_conf_pubkey() {
    awk -F'=' '/^PublicKey/ {gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}' "$CONF_FILE" 2>/dev/null
}

normalize_b64_key() {
    k="$1"
    [ -z "$k" ] && return 0
    len=${#k}
    rem=$((len % 4))
    if [ "$rem" -eq 2 ]; then
        k="${k}=="
    elif [ "$rem" -eq 3 ]; then
        k="${k}="
    fi
    printf "%s" "$k"
}

extract_account_privkey() {
    [ -f "$WGCF_ACCOUNT" ] || return 1
    awk -F"'" '/^private_key[ \t]*=/ {print $2; exit}' "$WGCF_ACCOUNT" 2>/dev/null
}

extract_profile_privkey() {
    [ -f "$WGCF_PROFILE" ] || return 1
    awk -F'=' '/^PrivateKey[ \t]*=/ {gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}' "$WGCF_PROFILE" 2>/dev/null
}

is_valid_wg_key() {
    k=$(normalize_b64_key "$1")
    [ -n "$k" ] || return 1
    case "$k" in
        *\**) return 1 ;;
    esac
    printf "%s" "$k" | grep -Eq '^[A-Za-z0-9+/]{42,43}=$|^[A-Za-z0-9+/]{44}$'
}

sanitize_conf_private_key() {
    [ -f "$CONF_FILE" ] || return 0
    cur_key=$(awk -F'=' '/^PrivateKey[ \t]*=/ {gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}' "$CONF_FILE" 2>/dev/null)
    if is_valid_wg_key "$cur_key"; then
        return 0
    fi

    fallback_key=""
    cand=$(extract_profile_privkey)
    is_valid_wg_key "$cand" && fallback_key="$cand"

    if [ -z "$fallback_key" ]; then
        cand=$(extract_account_privkey)
        is_valid_wg_key "$cand" && fallback_key="$cand"
    fi

    [ -n "$fallback_key" ] || return 1

    tmp_conf="$CONF_FILE.tmp"
    awk -v pk="$fallback_key" '
        BEGIN { replaced = 0 }
        /^[ \t]*PrivateKey[ \t]*=/ {
            if (!replaced) {
                printf "PrivateKey = %s\n", pk
                replaced = 1
            }
            next
        }
        { print }
    ' "$CONF_FILE" > "$tmp_conf" 2>/dev/null && [ -s "$tmp_conf" ] && mv "$tmp_conf" "$CONF_FILE"
    rm -f "$tmp_conf" 2>/dev/null
    chmod 0600 "$CONF_FILE" 2>/dev/null
    log_msg "Restored masked/invalid PrivateKey in $CONF_FILE from saved WARP profile/account."
}

resolve_endpoint() {
    raw_ep="$1"
    [ -z "$raw_ep" ] && raw_ep="engage.cloudflareclient.com:2408"

    case "$raw_ep" in
        \[*\]*)
            host=$(echo "$raw_ep" | sed -n 's/^\[\([^]]*\)\]:\([0-9]*\)$/\1/p')
            port=$(echo "$raw_ep" | sed -n 's/^\[\([^]]*\)\]:\([0-9]*\)$/\2/p')
            [ -z "$port" ] && port="2408"
            printf "[%s]:%s" "$host" "$port"
            return 0
            ;;
    esac

    host=$(echo "$raw_ep" | awk -F':' '{print $1}')
    port=$(echo "$raw_ep" | awk -F':' '{print $2}')
    [ -z "$port" ] && port="2408"

    if echo "$host" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'; then
        printf "%s:%s" "$host" "$port"
        return 0
    fi

    ip_resolved=""
    if command -v ping >/dev/null 2>&1; then
        ping_line=$(ping -4 -c 1 -W 2 "$host" 2>/dev/null | head -n 2 | tail -n 1)
        ip_resolved=$(echo "$ping_line" | sed -n 's/.*(\([0-9][0-9.]*\)).*/\1/p')
        if [ -z "$ip_resolved" ]; then
            ip_resolved=$(echo "$ping_line" | sed -n 's/.*from \([0-9][0-9.]*\).*/\1/p')
        fi
    fi

    if echo "$ip_resolved" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'; then
        printf "%s:%s" "$ip_resolved" "$port"
    else
        printf "162.159.192.1:%s" "$port"
    fi
}

get_uplink_table() {
    ep_ip="$1"
    if [ -n "$ep_ip" ] && echo "$ep_ip" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'; then
        route_out=$(ip route get "$ep_ip" 2>/dev/null)
        dev_name=$(echo "$route_out" | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -n 1)
        if [ -n "$dev_name" ] && [ "$dev_name" != "$IFACE" ]; then
            if ip route show table "$dev_name" 2>/dev/null | grep -q "default"; then
                printf "%s" "$dev_name"
                return 0
            fi
        fi
    fi

    for tbl in wlan0 rmnet_data3 rmnet_data2 rmnet_data1 rmnet_data0 ccmni0; do
        if ip route show table "$tbl" 2>/dev/null | grep -q "default"; then
            printf "%s" "$tbl"
            return 0
        fi
    done

    if ip route show table main 2>/dev/null | grep -q "default"; then
        printf "main"
        return 0
    fi

    printf "none"
}

get_uplink_fingerprint() {
    ep_raw=$(get_conf_endpoint_raw)
    ep_host=$(echo "$ep_raw" | awk -F':' '{print $1}')
    tbl=$(get_uplink_table "$ep_host")
    if [ "$tbl" = "none" ]; then
        printf "none"
        return 0
    fi
    if [ "$tbl" = "main" ]; then
        def_line=$(ip route show default 2>/dev/null | grep -v "dev $IFACE" | head -n 1)
    else
        def_line=$(ip route show table "$tbl" 2>/dev/null | grep "default" | head -n 1)
    fi
    printf "%s|%s" "$tbl" "$def_line"
}

fetch_public_ip() {
    force="${1:-0}"
    now=$(date +%s)

    if [ "$force" != "1" ] && [ -f "$IP_CACHE_FILE" ]; then
        cached_ts=$(awk -F'|' 'NR==1 {print $1+0}' "$IP_CACHE_FILE" 2>/dev/null)
        cached_ip=$(awk -F'|' 'NR==1 {print $2}' "$IP_CACHE_FILE" 2>/dev/null)
        if [ -n "$cached_ip" ] && [ "$cached_ip" != "N/A" ] && [ $((now - cached_ts)) -lt "$IP_CACHE_TTL" ]; then
            printf "%s" "$cached_ip"
            return 0
        fi
    fi

    ip_res=""
    if command -v curl >/dev/null 2>&1; then
        ip_res=$(curl -s --max-time 3 https://1.1.1.1/cdn-cgi/trace 2>/dev/null | awk -F'=' '/^ip=/ {print $2}')
    elif command -v wget >/dev/null 2>&1; then
        ip_res=$(wget -qO- -T 3 https://1.1.1.1/cdn-cgi/trace 2>/dev/null | awk -F'=' '/^ip=/ {print $2}')
    fi
    ip_res=$(echo "$ip_res" | tr -d '\r\n[:space:]')
    if [ -n "$ip_res" ]; then
        printf "%s|%s\n" "$now" "$ip_res" > "$IP_CACHE_FILE"
        printf "%s" "$ip_res"
    else
        printf "N/A"
    fi
}

measure_ping_ms() {
    force="${1:-0}"
    now=$(date +%s)

    if [ "$force" != "1" ] && [ -f "$PING_CACHE_FILE" ]; then
        cached_ts=$(awk -F'|' 'NR==1 {print $1+0}' "$PING_CACHE_FILE" 2>/dev/null)
        cached_rtt=$(awk -F'|' 'NR==1 {print $2}' "$PING_CACHE_FILE" 2>/dev/null)
        if [ -n "$cached_rtt" ] && [ $((now - cached_ts)) -lt "$PING_CACHE_TTL" ]; then
            printf "%s" "$cached_rtt"
            return 0
        fi
    fi

    ping_ms="N/A"
    if command -v ping >/dev/null 2>&1; then
        rtt=$(ping -c 1 -W 2 1.1.1.1 2>/dev/null | awk -F'time=' '/time=/ {print $2}' | awk '{print $1}')
        [ -n "$rtt" ] && ping_ms="$rtt"
    fi

    printf "%s|%s\n" "$now" "$ping_ms" > "$PING_CACHE_FILE"
    printf "%s" "$ping_ms"
}

update_module_description() {
    is_up="$1"
    cur_ip="$2"
    [ -f "$PROP_FILE" ] || return 0

    base_desc=$(m "$BASE_DESC_EN" "$BASE_DESC_RU" "$BASE_DESC_ZH")

    if [ "$is_up" = "1" ]; then
        if [ -n "$cur_ip" ] && [ "$cur_ip" != "N/A" ]; then
            status_prefix=$(m "✅Connected: ${cur_ip}" "✅Подключено: ${cur_ip}" "✅已连接: ${cur_ip}")
        else
            status_prefix=$(m "Connected" "Подключено" "已连接")
        fi
        new_desc="${status_prefix} | ${base_desc}"
    else
        new_desc="$base_desc"
    fi

    tmp_prop="$PROP_FILE.tmp"
    awk -v val="$new_desc" '
        BEGIN { replaced = 0 }
        /^description=/ {
            if (!replaced) {
                printf "description=%s\n", val
                replaced = 1
            }
            next
        }
        { print }
        END {
            if (!replaced) {
                printf "description=%s\n", val
            }
        }
    ' "$PROP_FILE" > "$tmp_prop" 2>/dev/null && [ -s "$tmp_prop" ] && mv "$tmp_prop" "$PROP_FILE"
    rm -f "$tmp_prop" 2>/dev/null
}

setup_dns() {
    dns_line=$(awk -F'=' '/^DNS/ {gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}' "$CONF_FILE")
    dns1=$(echo "$dns_line" | tr ',' '\n' | awk '{gsub(/^[ \t]+|[ \t]+$/,""); if ($0 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) {print; exit}}')
    dns2=$(echo "$dns_line" | tr ',' '\n' | awk '{gsub(/^[ \t]+|[ \t]+$/,""); if ($0 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) print}' | sed -n '2p')

    [ -z "$dns1" ] && dns1="1.1.1.1"
    [ -z "$dns2" ] && dns2="1.0.0.1"

    setprop net.dns1 "$dns1" 2>/dev/null
    setprop net.dns2 "$dns2" 2>/dev/null

    ip route replace "$dns1/32" dev "$IFACE" table "$RT_TABLE" 2>/dev/null
    ip route replace "$dns2/32" dev "$IFACE" table "$RT_TABLE" 2>/dev/null
    ip -6 route replace "$DNS6_PRIMARY/128" dev "$IFACE" table "$RT_TABLE" 2>/dev/null

    if command -v iptables >/dev/null 2>&1; then
        for dst in "$dns1" "$dns2" "1.1.1.1" "1.0.0.1"; do
            while iptables -t nat -D OUTPUT -p udp --dport 53 -j DNAT --to-destination "$dst:53" 2>/dev/null; do :; done
            while iptables -t nat -D OUTPUT -p tcp --dport 53 -j DNAT --to-destination "$dst:53" 2>/dev/null; do :; done
        done

        iptables -t nat -I OUTPUT 1 -p udp --dport 53 -j DNAT --to-destination "$dns1:53" 2>/dev/null
        iptables -t nat -I OUTPUT 1 -p tcp --dport 53 -j DNAT --to-destination "$dns1:53" 2>/dev/null
    fi

    if command -v ip6tables >/dev/null 2>&1; then
        while ip6tables -t nat -D OUTPUT -p udp --dport 53 -j DNAT --to-destination "[$DNS6_PRIMARY]:53" 2>/dev/null; do :; done
        while ip6tables -t nat -D OUTPUT -p tcp --dport 53 -j DNAT --to-destination "[$DNS6_PRIMARY]:53" 2>/dev/null; do :; done

        ip6tables -t nat -I OUTPUT 1 -p udp --dport 53 -j DNAT --to-destination "[$DNS6_PRIMARY]:53" 2>/dev/null
        ip6tables -t nat -I OUTPUT 1 -p tcp --dport 53 -j DNAT --to-destination "[$DNS6_PRIMARY]:53" 2>/dev/null
    fi

    log_msg "DNS configured: $dns1, $dns2 via $IFACE (NAT port 53 -> $dns1:53)."
}

cleanup_dns() {
    dns_line=$(awk -F'=' '/^DNS/ {gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}' "$CONF_FILE" 2>/dev/null)
    dns1=$(echo "$dns_line" | tr ',' '\n' | awk '{gsub(/^[ \t]+|[ \t]+$/,""); if ($0 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) {print; exit}}')
    dns2=$(echo "$dns_line" | tr ',' '\n' | awk '{gsub(/^[ \t]+|[ \t]+$/,""); if ($0 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) print}' | sed -n '2p')
    [ -z "$dns1" ] && dns1="1.1.1.1"
    [ -z "$dns2" ] && dns2="1.0.0.1"

    setprop net.dns1 "" 2>/dev/null
    setprop net.dns2 "" 2>/dev/null

    if command -v iptables >/dev/null 2>&1; then
        for dst in "$dns1" "$dns2" "1.1.1.1" "1.0.0.1"; do
            while iptables -t nat -D OUTPUT -p udp --dport 53 -j DNAT --to-destination "$dst:53" 2>/dev/null; do :; done
            while iptables -t nat -D OUTPUT -p tcp --dport 53 -j DNAT --to-destination "$dst:53" 2>/dev/null; do :; done
        done
    fi

    if command -v ip6tables >/dev/null 2>&1; then
        while ip6tables -t nat -D OUTPUT -p udp --dport 53 -j DNAT --to-destination "[$DNS6_PRIMARY]:53" 2>/dev/null; do :; done
        while ip6tables -t nat -D OUTPUT -p tcp --dport 53 -j DNAT --to-destination "[$DNS6_PRIMARY]:53" 2>/dev/null; do :; done
    fi
}

is_running() {
    ip link show "$IFACE" >/dev/null 2>&1
}

is_routing_healthy() {
    ip rule show 2>/dev/null | grep -q "fwmark $FWMARK" && \
    ip rule show 2>/dev/null | grep -q "lookup $RT_TABLE" && \
    ip route show table "$RT_TABLE" 2>/dev/null | grep -q "dev $IFACE"
}

trigger_handshake() {
    ep_raw=$(get_conf_endpoint_raw)
    ep=$(resolve_endpoint "$ep_raw")
    wg_bin=$(get_wg_bin)
    if [ -n "$wg_bin" ]; then
        pub_key=$(normalize_b64_key "$(get_conf_pubkey)")
        if [ -n "$pub_key" ] && [ -n "$ep" ]; then
            "$wg_bin" set "$IFACE" peer "$pub_key" endpoint "$ep" persistent-keepalive 25 2>/dev/null
        fi
    fi
    if command -v ping >/dev/null 2>&1; then
        ping -I "$IFACE" -c 1 -W 2 1.1.1.1 >/dev/null 2>&1
    fi
}

generate_cf_config() {
    lic="$1"
    wgcf_bin=$(get_wgcf_bin) || {
        echo "$(m "ERR: wgcf binary not found in $BIN_DIR" "ERR: бинарник wgcf не найден в $BIN_DIR" "ERR: 在 $BIN_DIR 中未找到 wgcf 二进制文件")"
        return 1
    }

    cd "$DATA_DIR" || return 1
    log_msg "Generating Cloudflare WARP config via wgcf..."

    if [ ! -f "$WGCF_ACCOUNT" ]; then
        "$wgcf_bin" register --accept-tos >> "$LOG_FILE" 2>&1
        rc=$?
        if [ $rc -ne 0 ]; then
            echo "$(m "ERR: wgcf register failed (see daemon.log)" "ERR: ошибка wgcf register (см. daemon.log)" "ERR: wgcf register 失败（详见 daemon.log）")"
            return 1
        fi
    fi

    if [ -n "$lic" ]; then
        "$wgcf_bin" update --license-key "$lic" >> "$LOG_FILE" 2>&1
        rc=$?
        if [ $rc -ne 0 ]; then
            echo "$(m "ERR: failed to apply WARP+ license (see daemon.log)" "ERR: ошибка применения лицензии WARP+ (см. daemon.log)" "ERR: 应用 WARP+ 密钥失败（详见 daemon.log）")"
            return 1
        fi
    fi

    "$wgcf_bin" generate >> "$LOG_FILE" 2>&1
    rc=$?

    if [ $rc -ne 0 ] || [ ! -f "$WGCF_PROFILE" ]; then
        echo "$(m "ERR: wgcf generate failed (see daemon.log)" "ERR: ошибка wgcf генерации (см. daemon.log)" "ERR: wgcf 生成配置失败（详见 daemon.log）")"
        return 1
    fi

    cp "$WGCF_PROFILE" "$CONF_FILE"
    chmod 0600 "$CONF_FILE"
    sanitize_conf_private_key
    log_msg "Config generated and saved to $CONF_FILE."
    echo "$(m "Generated successfully!" "Сгенерировано успешно!" "成功生成!")"
}

setup_routing() {
    ep_val="$1"
    [ -z "$ep_val" ] && ep_val=$(resolve_endpoint "$(get_conf_endpoint_raw)")
    ep_host_ip=$(echo "$ep_val" | awk -F':' '{print $1}')

    ip rule del fwmark "$FWMARK" priority 90 2>/dev/null
    ip rule del fwmark "$FWMARK" lookup main priority 100 2>/dev/null
    ip rule del from all lookup "$RT_TABLE" priority 200 2>/dev/null
    ip route flush table "$RT_TABLE" 2>/dev/null

    uplink_tbl=$(get_uplink_table "$ep_host_ip")
    [ "$uplink_tbl" = "none" ] && uplink_tbl="main"

    ip rule add fwmark "$FWMARK" lookup "$uplink_tbl" priority 90 2>/dev/null
    ip route replace default dev "$IFACE" table "$RT_TABLE" 2>/dev/null
    ip rule add from all lookup "$RT_TABLE" priority 200 2>/dev/null

    if ip -6 route show table main >/dev/null 2>&1; then
        ip -6 rule del fwmark "$FWMARK" priority 90 2>/dev/null
        ip -6 rule del fwmark "$FWMARK" lookup main priority 100 2>/dev/null
        ip -6 rule del from all lookup "$RT_TABLE" priority 200 2>/dev/null
        ip -6 route flush table "$RT_TABLE" 2>/dev/null

        ip -6 rule add fwmark "$FWMARK" lookup "$uplink_tbl" priority 90 2>/dev/null
        ip -6 route replace default dev "$IFACE" table "$RT_TABLE" 2>/dev/null
        ip -6 rule add from all lookup "$RT_TABLE" priority 200 2>/dev/null
    fi

    setup_dns
    log_msg "Routing configured: fwmark=$FWMARK -> table $uplink_tbl (prio 90), tunnel table $RT_TABLE -> $IFACE (prio 200)."
}

cleanup_routing() {
    ip rule del fwmark "$FWMARK" priority 90 2>/dev/null
    ip rule del fwmark "$FWMARK" lookup main priority 100 2>/dev/null
    ip rule del from all lookup "$RT_TABLE" priority 200 2>/dev/null
    ip route flush table "$RT_TABLE" 2>/dev/null

    ip -6 rule del fwmark "$FWMARK" priority 90 2>/dev/null
    ip -6 rule del fwmark "$FWMARK" lookup main priority 100 2>/dev/null
    ip -6 rule del from all lookup "$RT_TABLE" priority 200 2>/dev/null
    ip -6 route flush table "$RT_TABLE" 2>/dev/null

    cleanup_dns
}

post_boot_self_heal() {
    sleep 35
    is_manually_stopped && return 0
    [ "$(get_autostart)" = "1" ] || return 0
    [ "$(get_uplink_fingerprint)" = "none" ] && return 0

    xfer=$(read_transfer_counters)
    rx_now=$(echo "$xfer" | awk '{print $1+0}')
    tx_now=$(echo "$xfer" | awk '{print $2+0}')

    if ! is_running || ! is_routing_healthy || { [ "$rx_now" -eq 0 ] && [ "$tx_now" -eq 0 ]; }; then
        log_msg "Post-boot check: tunnel/counters inactive after boot (rx=$rx_now, tx=$tx_now), triggering one-shot restart..."
        restart_daemon >/dev/null 2>&1
    fi
}

fail_start() {
    cleanup_routing
    ip link del dev "$IFACE" 2>/dev/null
    rm -f "$PID_FILE" "$START_TIME_FILE" "$UPLINK_STATE_FILE" "$IP_CACHE_FILE" "$PING_CACHE_FILE"
    update_module_description "0" ""
}

start_daemon() {
    rm -f "$MANUAL_STOP_FILE"

    if is_running; then
        ep_raw=$(get_conf_endpoint_raw)
        ep=$(resolve_endpoint "$ep_raw")
        setup_routing "$ep"
        trigger_handshake
        cur_ip=$(fetch_public_ip "1")
        update_module_description "1" "$cur_ip"
        get_uplink_fingerprint > "$UPLINK_STATE_FILE"
        echo "$(m "Already launched!" "Уже запущено!" "已经推出!")"
        return 0
    fi

    sanitize_conf_private_key

    wg_bin=$(get_wg_bin) || {
        log_msg "ERROR: wg binary not found in $BIN_DIR."
        echo "$(m "ERR_NO_WG" "ОШИБКА: нет бинарника wg" "错误：缺少 wg 二进制文件")"
        return 1
    }

    log_msg "Starting native kernel WireGuard interface $IFACE..."

    priv_raw=$(awk -F'=' '/^PrivateKey/ {gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}' "$CONF_FILE")
    pub_raw=$(get_conf_pubkey)
    priv=$(normalize_b64_key "$priv_raw")
    pub=$(normalize_b64_key "$pub_raw")
    ep_raw=$(get_conf_endpoint_raw)
    ep=$(resolve_endpoint "$ep_raw")
    mtu=$(awk -F'=' '/^MTU/ {gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}' "$CONF_FILE")
    [ -z "$mtu" ] && mtu="1280"

    addr_line=$(awk -F'=' '/^Address/ {gsub(/^[ \t]+|[ \t]+$/,"",$2); print $2; exit}' "$CONF_FILE")
    addr_v4=$(echo "$addr_line" | tr ',' '\n' | awk '{gsub(/^[ \t]+|[ \t]+$/,""); if ($0 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\/[0-9]+$/) {print; exit}}')
    addr_v6=$(echo "$addr_line" | tr ',' '\n' | awk '{gsub(/^[ \t]+|[ \t]+$/,""); if ($0 ~ /:/) {print; exit}}')

    ip link del dev "$IFACE" 2>/dev/null

    if ! ip link add dev "$IFACE" type wireguard >> "$LOG_FILE" 2>&1; then
        log_msg "ERROR: ip link add dev $IFACE type wireguard failed."
        fail_start
        echo "$(m "ERR_LINK_ADD" "ОШИБКА: не удалось создать интерфейс" "错误：无法创建接口")"
        return 1
    fi

    tmp_wg="$DATA_DIR/runtime.wg"
    {
        echo "[Interface]"
        [ -n "$priv" ] && echo "PrivateKey = $priv"
        echo "FwMark = $FWMARK"
        echo "[Peer]"
        [ -n "$pub" ] && echo "PublicKey = $pub"
        [ -n "$ep" ] && echo "Endpoint = $ep"
        echo "AllowedIPs = 0.0.0.0/0, ::/0"
        echo "PersistentKeepalive = 25"
    } > "$tmp_wg"
    chmod 0600 "$tmp_wg" 2>/dev/null

    "$wg_bin" setconf "$IFACE" "$tmp_wg" >> "$LOG_FILE" 2>&1
    wg_rc=$?
    rm -f "$tmp_wg"

    if [ "$wg_rc" -ne 0 ]; then
        log_msg "ERROR: wg setconf failed (rc=$wg_rc)."
        fail_start
        echo "$(m "ERR_WG_SETCONF" "ОШИБКА: сбой wg setconf" "错误：wg setconf 失败")"
        return 1
    fi

    [ -n "$addr_v4" ] && ip addr add "$addr_v4" dev "$IFACE" 2>/dev/null
    [ -n "$addr_v6" ] && ip -6 addr add "$addr_v6" dev "$IFACE" 2>/dev/null
    ip link set mtu "$mtu" up dev "$IFACE" >> "$LOG_FILE" 2>&1

    if ! ip link show "$IFACE" | grep -q "UP"; then
        log_msg "ERROR: interface $IFACE did not come UP."
        fail_start
        echo "$(m "ERR_LINK_UP" "ОШИБКА: интерфейс не поднялся" "错误：接口未能启动")"
        return 1
    fi

    setup_routing "$ep"
    trigger_handshake
    echo "$$" > "$PID_FILE"
    date +%s > "$START_TIME_FILE"
    get_uplink_fingerprint > "$UPLINK_STATE_FILE"
    cur_ip=$(fetch_public_ip "1")
    update_module_description "1" "$cur_ip"
    log_msg "Native WireGuard interface $IFACE is UP (Endpoint: $ep, IP: $cur_ip)."
    echo "$(m "Started!" "Запущено!" "推出!")"
    return 0
}

down_interface() {
    cleanup_routing
    ip link del dev "$IFACE" 2>/dev/null
    rm -f "$PID_FILE" "$START_TIME_FILE" "$UPLINK_STATE_FILE" "$IP_CACHE_FILE" "$PING_CACHE_FILE"
    update_module_description "0" ""
}

stop_daemon() {
    echo "1" > "$MANUAL_STOP_FILE"
    log_msg "Stopping WireGuard interface $IFACE..."
    down_interface
    log_msg "Stopped."
    echo "$(m "Stopped!" "Остановлено!" "恢复!")"
}

restart_daemon() {
    rm -f "$MANUAL_STOP_FILE"
    log_msg "Restarting WireGuard interface $IFACE..."
    down_interface
    sleep 1
    start_daemon
}

ensure_network_state() {
    [ "$(get_netwatch)" = "0" ] && return 0

    fp=$(get_uplink_fingerprint)
    prev_fp=""
    [ -f "$UPLINK_STATE_FILE" ] && prev_fp=$(cat "$UPLINK_STATE_FILE" 2>/dev/null)

    if [ "$fp" = "none" ]; then
        if [ "$prev_fp" != "none" ]; then
            echo "none" > "$UPLINK_STATE_FILE"
            log_msg "No active uplink detected (Wi-Fi/mobile off)."
        fi
        return 0
    fi

    if is_manually_stopped; then
        echo "$fp" > "$UPLINK_STATE_FILE"
        return 0
    fi

    if ! is_running; then
        if [ "$(get_autostart)" = "1" ]; then
            log_msg "Uplink ready ($fp) and autostart is enabled; starting $IFACE..."
            start_daemon >/dev/null 2>&1
        fi
        return 0
    fi

    if [ "$fp" != "$prev_fp" ] || [ "$prev_fp" = "none" ] || ! is_routing_healthy; then
        log_msg "Uplink/routing change detected ($prev_fp -> $fp); refreshing routes and triggering WireGuard handshake..."
        ep_raw=$(get_conf_endpoint_raw)
        ep=$(resolve_endpoint "$ep_raw")
        ip link set dev "$IFACE" up 2>/dev/null
        setup_routing "$ep"
        trigger_handshake
        echo "$fp" > "$UPLINK_STATE_FILE"
        cur_ip=$(fetch_public_ip "1")
        update_module_description "1" "$cur_ip"
    fi
}

watch_loop() {
    if [ -f "$WATCH_PID_FILE" ]; then
        old_pid=$(cat "$WATCH_PID_FILE" 2>/dev/null | tr -d '[:space:]')
        if [ -n "$old_pid" ] && [ "$old_pid" != "$$" ] && kill -0 "$old_pid" 2>/dev/null; then
            exit 0
        fi
    fi
    echo "$$" > "$WATCH_PID_FILE"
    log_msg "Network watcher started (pid=$$, active_interval=${WATCH_INTERVAL}s, screen_off_interval=${SLEEP_SCREEN_OFF}s)."

    while true; do
        ensure_network_state
        if is_screen_interactive; then
            sleep "$WATCH_INTERVAL"
        else
            sleep "$SLEEP_SCREEN_OFF"
        fi
    done
}

read_transfer_counters() {
    out_rx=0
    out_tx=0

    sys_rx_file="/sys/class/net/$IFACE/statistics/rx_bytes"
    sys_tx_file="/sys/class/net/$IFACE/statistics/tx_bytes"
    if [ -r "$sys_rx_file" ] && [ -r "$sys_tx_file" ]; then
        sys_rx=$(cat "$sys_rx_file" 2>/dev/null | tr -d '[:space:]')
        sys_tx=$(cat "$sys_tx_file" 2>/dev/null | tr -d '[:space:]')
        case "$sys_rx" in ''|*[!0-9]*) sys_rx=0 ;; esac
        case "$sys_tx" in ''|*[!0-9]*) sys_tx=0 ;; esac
        out_rx="$sys_rx"
        out_tx="$sys_tx"
    fi

    if [ "${out_rx:-0}" -eq 0 ] && [ "${out_tx:-0}" -eq 0 ] && [ -r /proc/net/dev ]; then
        line=$(awk -F'[: ]+' -v dev="$IFACE" '{
            for (i=1; i<=NF; i++) {
                if ($i == dev) {
                    print $(i+1)+0, $(i+9)+0
                    exit
                }
            }
        }' /proc/net/dev 2>/dev/null)
        if [ -n "$line" ]; then
            out_rx=$(echo "$line" | awk '{print $1+0}')
            out_tx=$(echo "$line" | awk '{print $2+0}')
        fi
    fi

    if [ "${out_rx:-0}" -eq 0 ] && [ "${out_tx:-0}" -eq 0 ] && is_running; then
        wg_bin=$(get_wg_bin 2>/dev/null)
        if [ -n "$wg_bin" ]; then
            wg_xfer=$("$wg_bin" show "$IFACE" transfer 2>/dev/null | awk '{rx+=$2; tx+=$3} END {print rx+0, tx+0}')
            if [ -n "$wg_xfer" ]; then
                out_rx=$(echo "$wg_xfer" | awk '{print $1+0}')
                out_tx=$(echo "$wg_xfer" | awk '{print $2+0}')
            fi
        fi
    fi

    printf "%s %s" "${out_rx:-0}" "${out_tx:-0}"
}

print_stats() {
    running="0"
    is_running && running="1"

    uptime_sec=0
    if [ "$running" = "1" ] && [ -f "$START_TIME_FILE" ]; then
        now=$(date +%s)
        st=$(cat "$START_TIME_FILE" 2>/dev/null || echo "$now")
        uptime_sec=$((now - st))
        [ "$uptime_sec" -lt 0 ] && uptime_sec=0
    fi

    rx_bytes=0
    tx_bytes=0
    xfer_pair=$(read_transfer_counters)
    if [ -n "$xfer_pair" ]; then
        rx_bytes=$(echo "$xfer_pair" | awk '{print $1+0}')
        tx_bytes=$(echo "$xfer_pair" | awk '{print $2+0}')
    fi

    endpoint=$(get_conf_endpoint_raw)
    [ -z "$endpoint" ] && endpoint="engage.cloudflareclient.com:2408"

    ping_ms="N/A"
    public_ip="N/A"
    if [ "$running" = "1" ]; then
        ping_ms=$(measure_ping_ms "0")
        public_ip=$(fetch_public_ip "0")
    fi

    update_module_description "$running" "$public_ip"

    autostart=$(get_autostart)
    netwatch=$(get_netwatch)
    conf_escaped=$(awk '
        {
            gsub(/\\/,"\\\\");
            gsub(/"/,"\\\"");
            gsub(/\r/,"");
            gsub(/\t/,"\\t");
            if ($0 ~ /^[ \t]*PrivateKey[ \t]*=/) {
                sub(/=[ \t]*.*/, "= ********");
            }
            printf "%s\\n", $0;
        }
    ' "$CONF_FILE" 2>/dev/null)

    printf '{"running":%s,"iface":"%s","endpoint":"%s","ping_ms":"%s","public_ip":"%s","rx_bytes":%s,"tx_bytes":%s,"uptime_sec":%s,"autostart":%s,"netwatch":%s,"config":"%s"}\n' \
        "$running" "$IFACE" "$endpoint" "$ping_ms" "$public_ip" "${rx_bytes:-0}" "${tx_bytes:-0}" "$uptime_sec" "$autostart" "$netwatch" "$conf_escaped"
}

set_flag_value() {
    file="$1"
    prefix="$2"
    val=$(printf "%s" "$3" | tr -d '[:space:]')
    if [ "$val" != "0" ] && [ "$val" != "1" ]; then
        echo "$(m "ERR_INVALID_FLAG" "ERR_INVALID_FLAG" "ERR_INVALID_FLAG")"
        return 1
    fi
    echo "$val" > "$file"
    echo "${prefix}_${val}"
}

case "$1" in
    start) start_daemon ;;
    stop) stop_daemon ;;
    restart) restart_daemon ;;
    ensure) ensure_network_state ;;
    watch) watch_loop ;;
    post-boot-heal) post_boot_self_heal ;;
    generate) generate_cf_config "$2" ;;
    stats) print_stats ;;
    set-autostart) set_flag_value "$AUTOSTART_FILE" "AUTOSTART" "$2" ;;
    set-netwatch) set_flag_value "$NETWATCH_FILE" "NETWATCH" "$2" ;;
    *) echo "Usage: $0 {start|stop|restart|ensure|watch|post-boot-heal|generate [license]|stats|set-autostart 0|1|set-netwatch 0|1}" ;;
esac
