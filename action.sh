#!/system/bin/sh

MODDIR="${0%/*}"
DAEMON_SH="$MODDIR/scripts/wg_cf_daemon.sh"
DATA_DIR="/data/adb/wg_cf"
WATCH_PID_FILE="$DATA_DIR/watch.pid"
LOG_FILE="$DATA_DIR/daemon.log"
LANG_DIR="$MODDIR/webroot/lang"

loc=$(settings get system system_locales 2>/dev/null)
[ -n "$loc" ] && [ "$loc" != "null" ] || loc=$(getprop persist.sys.locale)
[ -n "$loc" ] || loc=$(getprop ro.product.locale)

case "$loc" in
    ru*) LANG_UI=ru ;;
    zh*) LANG_UI=zh ;;
    *) LANG_UI=en ;;
esac

# Fallback на en, если для языка нет файла локализации
[ -f "$LANG_DIR/$LANG_UI.json" ] || LANG_UI=en

# m "English" "Russian" "Chinese (optional)"
m() {
    case "$LANG_UI" in
        ru) echo "$2" ;;
        zh) [ -n "$3" ] && echo "$3" || echo "$1" ;;
        *) echo "$1" ;;
    esac
}

[ -f "$DAEMON_SH" ] || {
    echo "$(m "Error: wg_cf_daemon.sh not found" "Ошибка: wg_cf_daemon.sh не найден" "错误：未找到 wg_cf_daemon.sh")"
    exit 1
}

mkdir -p "$DATA_DIR"
chmod 0755 "$DAEMON_SH" 2>/dev/null

is_watch_alive() {
    pid="$1"
    [ -n "$pid" ] || return 1
    case "$pid" in ''|*[!0-9]*) return 1 ;; esac
    kill -0 "$pid" 2>/dev/null || return 1
    if [ -r "/proc/$pid/cmdline" ]; then
        cmdline=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)
        echo "$cmdline" | grep -q "wg_cf_daemon.sh" && echo "$cmdline" | grep -q "watch"
        return $?
    fi
    return 0
}

echo "$(m "Restarting WGManagerCloudflare daemon..." "Перезапуск демона WGManagerCloudflare..." "正在重启 WGManagerCloudflare 守护进程...")"
out=$(sh "$DAEMON_SH" restart 2>&1)
rc=$?
echo "$out"

wpid=""
[ -f "$WATCH_PID_FILE" ] && wpid=$(cat "$WATCH_PID_FILE" 2>/dev/null | tr -d '[:space:]')
if ! is_watch_alive "$wpid"; then
    rm -f "$WATCH_PID_FILE"
    nohup sh "$DAEMON_SH" watch >> "$LOG_FILE" 2>&1 &
fi

exit $rc
