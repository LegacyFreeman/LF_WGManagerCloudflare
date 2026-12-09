#!/system/bin/sh

MODDIR="${0%/*}"
DAEMON_SH="$MODDIR/scripts/wg_cf_daemon.sh"
DATA_DIR="/data/adb/wg_cf"
AUTOSTART_FILE="$DATA_DIR/autostart"
LOG_FILE="$DATA_DIR/daemon.log"
WATCH_PID_FILE="$DATA_DIR/watch.pid"

[ -f "$DAEMON_SH" ] || exit 0
mkdir -p "$DATA_DIR"
chmod 0755 "$DAEMON_SH" 2>/dev/null

is_watch_alive() {
    pid="$1"
    [ -n "$pid" ] || return 1
    case "$pid" in ''|*[!0-9]*) return 1 ;; esac
    kill -0 "$pid" 2>/dev/null || return 1
    if [ -r "/proc/$pid/cmdline" ]; then
        cmdline=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)
        echo "$cmdline" \vert{} grep -q "wg_cf_daemon.sh" && echo "$cmdline" | grep -q "watch"
        return $?
    fi
    return 0
}

while [ "$(getprop sys.boot_completed)" != "1" ]; do
    sleep 2
done

waited=0
while [ "$waited" -lt 30 ]; do
    if ip route show 2>/dev/null | grep -q "default" || \
       ip route show table wlan0 2>/dev/null | grep -q "default" || \
       ip route show table rmnet_data0 2>/dev/null | grep -q "default" || \
       ip route show table rmnet_data1 2>/dev/null | grep -q "default" || \
       ip route show table rmnet_data2 2>/dev/null | grep -q "default"; then
        if ping -4 -c 1 -W 2 1.1.1.1 >/dev/null 2>&1; then
            break
        fi
    fi
    sleep 2
    waited=$((waited + 2))
done

sleep 1

autostart="1"
[ -f "$AUTOSTART_FILE" ] && autostart=$(cat "$AUTOSTART_FILE" 2>/dev/null | tr -d '[:space:]')

if [ "$autostart" = "1" ]; then
    sh "$DAEMON_SH" start >> "$LOG_FILE" 2>&1
    (sh "$DAEMON_SH" post-boot-heal >> "$LOG_FILE" 2>&1) &
fi

wpid=""
[ -f "$WATCH_PID_FILE" ] && wpid=$(cat "$WATCH_PID_FILE" 2>/dev/null | tr -d '[:space:]')
if ! is_watch_alive "$wpid"; then
    rm -f "$WATCH_PID_FILE"
    nohup sh "$DAEMON_SH" watch >> "$LOG_FILE" 2>&1 &
fi
