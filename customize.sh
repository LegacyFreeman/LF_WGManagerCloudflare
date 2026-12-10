#!/system/bin/sh
SKIPUNZIP=1

DATA_BIN_DIR="/data/adb/wg_cf/bin"
PROP_FILE="$MODPATH/module.prop"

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

DESC_EN="🛡️Manager of native Wireguard with Cloudflare WARP/WARP+ support (IPv4/IPv6)"
DESC_RU="🛡️Менеджер нативного Wireguard с поддержкой Cloudflare WARP/WARP+ (IPv4/IPv6)"
DESC_ZH="🛡️支持 Cloudflare WARP/WARP+ 的原生 Wireguard 管理器（IPv4/IPv6)"

DESC_VAL="$(m "$DESC_EN" "$DESC_RU" "$DESC_ZH")"

ui_print "$(m "- Extracting module files..." "- Распаковка файлов модуля..." "- 正在解压模块文件...")"
unzip -o "$ZIPFILE" -d "$MODPATH" >&2

if [ -f "$PROP_FILE" ]; then
    tmp_prop="$MODPATH/module.prop.tmp"
    awk -v desc="$DESC_VAL" '
        BEGIN { updated = 0 }
        /^description=/ {
            print "description=" desc
            updated = 1
            next
        }
        { print }
        END {
            if (!updated) print "description=" desc
        }
    ' "$PROP_FILE" > "$tmp_prop" && mv "$tmp_prop" "$PROP_FILE"
    rm -f "$tmp_prop" 2>/dev/null
    chmod 0644 "$PROP_FILE"
fi

ui_print "$(m "- Checking kernel WireGuard support..." "- Проверка поддержки WireGuard в ядре..." "- 正在检查内核 WireGuard 支持...")"

wg_supported=0

if [ -e /proc/net/wireguard ]; then
    wg_supported=1
fi

if [ "$wg_supported" -eq 0 ] && command -v modprobe >/dev/null 2>&1; then
    modprobe wireguard >/dev/null 2>&1 && wg_supported=1
fi

if [ "$wg_supported" -eq 0 ] && command -v ip >/dev/null 2>&1; then
    ip link del dev wg_probe_test >/dev/null 2>&1
    if ip link add dev wg_probe_test type wireguard >/dev/null 2>&1; then
        wg_supported=1
        ip link del dev wg_probe_test >/dev/null 2>&1
    fi
fi

if [ "$wg_supported" -eq 0 ] && [ -r /proc/kallsyms ]; then
    if grep -qE 'wireguard_init|wg_netlink_register' /proc/kallsyms 2>/dev/null; then
        wg_supported=1
    fi
fi

if [ "$wg_supported" -ne 1 ]; then
    ui_print "$(m "! Current kernel does not support native WireGuard." "! Текущее ядро не поддерживает нативный WireGuard." "! 当前内核不支持原生 WireGuard。")"
    ui_print "$(m "! Skipping installation." "! Установка прервана." "! 已跳过安装。")"
    rm -rf "$MODPATH"
    abort "$(m "! Kernel WireGuard support is required" "! Требуется поддержка WireGuard в ядре" "! 需要内核支持 WireGuard")"
fi

ui_print "$(m "- Kernel WireGuard support detected." "- Обнаружена поддержка WireGuard в ядре." "- 已检测到内核 WireGuard 支持。")"

mkdir -p "$DATA_BIN_DIR"

if [ -d "$MODPATH/bin" ]; then
    ui_print "$(m "- Installing binaries to $DATA_BIN_DIR..." "- Установка бинарников в $DATA_BIN_DIR..." "- 正在将二进制文件安装到 $DATA_BIN_DIR...")"
    rm -rf "${DATA_BIN_DIR:?}"/*
    for f in "$MODPATH/bin"/*; do
        [ -e "$f" ] || continue
        cp -f "$f" "$DATA_BIN_DIR/"
    done
    rm -rf "$MODPATH/bin"
fi

set_perm_recursive "$MODPATH" 0 0 0755 0644
[ -d "$MODPATH/scripts" ] && set_perm_recursive "$MODPATH/scripts" 0 0 0755 0755
[ -f "$MODPATH/action.sh" ] && chmod 0755 "$MODPATH/action.sh"
[ -f "$MODPATH/service.sh" ] && chmod 0755 "$MODPATH/service.sh"
set_perm_recursive "$DATA_BIN_DIR" 0 0 0755 0755

if [ ! -x "$DATA_BIN_DIR/wg" ]; then
    ui_print "$(m "! Warning: 'wg' not found in $DATA_BIN_DIR" "! Внимание: 'wg' не найден в $DATA_BIN_DIR" "! 警告：在 $DATA_BIN_DIR 中未找到 'wg'")"
fi
if [ ! -x "$DATA_BIN_DIR/wgcf" ]; then
    ui_print "$(m "! Warning: 'wgcf' not found in $DATA_BIN_DIR" "! Внимание: 'wgcf' не найден в $DATA_BIN_DIR" "! 警告：在 $DATA_BIN_DIR 中未找到 'wgcf'")"
fi

ui_print "$(m "- Installation complete!" "- Установка завершена!" "- 安装完成！")"
ui_print "$(m "- Management will be available on WebUI." "- Управление будет доступно в WebUI." "- 管理将在 WebUI 上提供。")"
ui_print "$(m "- A reboot is required." "- Требуется перезагрузка." "- 需要重启设备。")"

exit 0
