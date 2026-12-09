#!/system/bin/sh

MODDIR="${0%/*}"
DAEMON_SH="$MODDIR/scripts/wg_cf_daemon.sh"
DATA_DIR="/data/adb/wg_cf"
WATCH_PID_FILE="$DATA_DIR/watch.pid"
LOG_FILE="$DATA_DIR/daemon.log"

[ -f "$DAEMON_SH" ] || {
    echo "Error: wg_cf_daemon.sh not found"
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
        echo "$cmdline" \vert{} grep -q "wg_cf_daemon.sh" && echo "$cmdline" | grep -q "watch"
        return $?
    fi
    return 0
}

echo "Restarting WGManagerCloudflare daemon..."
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
