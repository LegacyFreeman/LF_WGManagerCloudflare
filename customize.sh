#!/system/bin/sh
SKIPUNZIP=1

DATA_BIN_DIR="/data/adb/wg_cf/bin"

ui_print "- Extracting module files..."
unzip -o "$ZIPFILE" -d "$MODPATH" >&2

ui_print "- Checking kernel WireGuard support..."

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
    ui_print "! Current kernel does not support native WireGuard."
    ui_print "! Skipping installation."
    rm -rf "$MODPATH"
    abort "! Kernel WireGuard support is required"
fi

ui_print "- Kernel WireGuard support detected."

mkdir -p "$DATA_BIN_DIR"

if [ -d "$MODPATH/bin" ]; then
    ui_print "- Installing binaries to $DATA_BIN_DIR..."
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
    ui_print "! Warning: 'wg' not found in $DATA_BIN_DIR"
fi
if [ ! -x "$DATA_BIN_DIR/wgcf" ]; then
    ui_print "! Warning: 'wgcf' not found in $DATA_BIN_DIR"
fi

exit 0
