#!/bin/bash
# 8.5 on-demand companion. Reuse the existing web service and application mounts.
set -eu
umask 077
export PATH=/usr/local/bin:/usr/local/sbin:/bin:/usr/sbin:/usr/bin:/sbin
unset LD_PRELOAD LD_LIBRARY_PATH DBUS_SESSION_BUS_ADDRESS DBUS_SYSTEM_BUS_ADDRESS
BASE=/var/car-menu/carplay-d
PKG=/var/car-menu/carplay-v5
BIN=$PKG/exec/carplay-d
WAIT=$PKG/exec/carplay-wait
SVC=$PKG/exec/carplay-app
ACTIVE=/opt/games/run/chromium/config.active
CHECK=$PKG/check.sh
WEB=/usr/tesla/UI/assets/web-apps/carplay.native
DATA=$BASE/data
RUN=$PKG/run/v3
LOG=/var/log/carplay
NS=/var/run/netns/chromium
die(){ echo "CarPlay: $*" >&2;exit 1; }
test "$(id -u)" = 0 || die "requires root"
# Preserve service traversal when the first invocation creates the shared parent.
test -d /var/car-menu || mkdir -m 755 /var/car-menu
test "$(cd -- "$(dirname -- "$0")" && pwd -P)" = "$PKG" || die "expected $PKG/start.sh"
trusted(){
    local f
    for f in "$@";do
        test ! -L "$f" && test "$(stat -c %u "$f")" = 0 &&
            test -z "$(find "$f" -maxdepth 0 -perm /022 -print)" || die "untrusted or missing path: $f"
    done
}
trusted /var/car-menu "$PKG" "$PKG/exec" "$PKG/run"
mkdir -p "$RUN"
test ! -L "$RUN" && test "$(stat -c '%u:%a' "$RUN")" = 0:700 || die "unsafe runtime directory"
cd /
exec 9>"$RUN/lock"
flock -n 9 || die "busy"

# Check both the original process start time and the executable. Never kill by name.
own(){
    test -s "$RUN/pid" || return 1
    read -r pid birth <"$RUN/pid" || return 1
    [[ "$pid" =~ ^[1-9][0-9]*$ ]] && test -r "/proc/$pid/stat" &&
    test "$(awk '{print $22}' "/proc/$pid/stat" 2>/dev/null)" = "$birth" &&
    test "/proc/$pid/exe" -ef /sbin/runsv && test "/proc/$pid/cwd" -ef "$SVC"
}
managed(){
    local m
    own && read -r m < "$SVC/supervise/pid" && [[ "$m" =~ ^[1-9][0-9]*$ ]] &&
    test "/proc/$m/exe" -ef "$WAIT" && test "$(awk '{print $4}' "/proc/$m/stat" 2>/dev/null)" = "$pid"
}
stop(){
    if own; then
        kill -TERM "$pid" || return 1
        for n in {1..50};do own || break; sleep .2;done
        if own;then die "receiver still running";fi
    fi
    if pgrep -x carplay-wait >/dev/null;then die "manager still active; keeping runtime files";fi
    for n in {1..25};do pgrep -x carplay-d >/dev/null || break; sleep .2;done
    if pgrep -x carplay-d >/dev/null;then die "receiver still active; keeping runtime files";fi
    rm -f "$RUN/pid" "$RUN/log.pipe" "$RUN/receiver"
    echo "CarPlay stopped. Data retained."
}
case "${1:-start}" in
    stop) stop;exit 0;;
    start) ;;
    *) die "expected start or stop";;
esac
trusted "$BIN" "$WAIT" "$CHECK" "$SVC" "$SVC/run"
test -x /sbin/runsv && test -x "$SVC/run" || die "service unavailable"
powered(){
    /bin/bash "$CHECK" front
}
state(){
    set -o pipefail
    nsenter --net="$NS" curl -q --noproxy '*' -fs --max-time 2 http://127.0.0.1:49530/api/status |
        jq -er 'select(.ok == true and ((.phase == "STANDBY" and .launcher=="8.5") or
                     ((.netns.attached_netns // []) | index("/var/run/netns/chromium") != null))) |
                "phase=\(.phase // "unknown") transport=\(.connected_transport // "none") frames=\(.video.frames_total // 0)"'
}
report(){
    local status
    managed || return 1
    if test -f "$NS" && grep -Fxq "$WEB" "$ACTIVE" 2>/dev/null;then
        status=$(state) && test -n "$status" || return 1
        echo "CarPlay 8.5 supervisor pid=$pid $status"
    else
        echo "CarPlay 8.5 supervisor pid=$pid armed; open CarPlay to enter standby"
    fi
}
if own;then
    report || die "supervisor running, app endpoint in transition or unreachable"
    exit 0
fi
test -x "$WAIT" && test -x "$BIN" && test -f "$WEB/http/index.html" && test -r "$WEB/webapp.json" || die "incomplete application image"
if pgrep -x carplay-d >/dev/null;then die "old receiver still running, stop it with its original stop.sh first";fi
if pgrep -x carplay-wait >/dev/null;then die "previous manager still running";fi
# Never carry a receiver PID across sessions or boots.
rm -f "$RUN/receiver"
test "$(id -u nobody)" = 65534 && /sbin/chpst -u nobody /bin/sh -c 'test -x "$1"' _ "$WAIT" || die "standby executable not accessible to nobody"
# The selected stack and the controller published by udev must both be ready.
case "$(/usr/bin/bt-type)" in
    bluez-qca)
        test -c /dev/ttyBT && test -d /sys/bus/platform/devices/BTQC6595:00 &&
            test ! -d /sys/bus/platform/devices/TCU0001:00 || die "local QCA UART or board mismatch"
        export CARPLAY_SAP_BACKEND=standalone ;;
    bluez-tcu) export CARPLAY_SAP_BACKEND=tcu ;;
    qca|qca-*) die "Synergy selected, front BlueZ is unavailable" ;;
    *) die "unsupported front Bluetooth profile" ;;
esac
powered || echo "CarPlay: front Bluetooth is not ready yet" >&2
/sbin/chpst -u bt /bin/sh -c 'test -x "$1"' _ "$BIN" || die "receiver executable not accessible to bt"
for u in bt tesla log;do id "$u" >/dev/null || die "missing service account";done
for dir in /var/car-menu "$BASE";do
    test ! -L "$dir" || die "unexpected symlink"
    test -d "$dir" || mkdir -m 755 "$dir"
    test "$(stat -c %u "$dir")" = 0 || die "unexpected directory owner"
    test -z "$(find "$dir" -maxdepth 0 -perm /022 -print)" || die "untrusted parent directory"
done
for dir in "$DATA" "$DATA/offline-mfi" "$LOG";do
    test ! -L "$dir" || die "unexpected symlink"
    test -d "$dir" || mkdir -m 700 "$dir"
done
test -z "$(find "$DATA" \( -type l -o -type f -links +1 \) -print -quit)" || die "linked data file"
for f in identity.pk8 certificate.p7b;do
    test -f "$DATA/offline-mfi/$f" && test -s "$DATA/offline-mfi/$f" || die "receiver identity not provisioned"
done
if test ! -e "$DATA/prefs.json";then
    printf '%s\n' '{"mode":"wireless","width":1180,"height":1040,"width_mm":240,"fps":60,"hevc":false,"tesla_bt_audio_bypass":true,"statusbar_visible":false}' >"$DATA/prefs.json"
fi
chown -R bt:bt "$DATA"
chmod 700 "$DATA" "$DATA/offline-mfi"
chmod 600 "$DATA/offline-mfi/"{identity.pk8,certificate.p7b} "$DATA/prefs.json"
/sbin/chpst -u bt /bin/sh -c 'test -w "$1" && test -r "$1/offline-mfi/identity.pk8" && test -r "$1/offline-mfi/certificate.p7b"' _ "$DATA" || die "receiver data inaccessible"
# svlogd opens its current directory. Start there, as log, and cap rotation.
test ! -L "$LOG/config" || die "unexpected log config"
chown log:log "$LOG"
chmod 700 "$LOG"
/sbin/chpst -u log /bin/sh -c 'printf "s262144\nn2\n" >"$1/config"' _ "$LOG"
rm -f "$RUN/log.pipe"
mkfifo -m 600 "$RUN/log.pipe"
(cd "$LOG" && exec nohup /sbin/chpst -u log /sbin/svlogd -tt "$LOG") <"$RUN/log.pipe" >/dev/null 2>"$RUN/logger.err" 9>&- &
logger_pid=$!
export CARPLAY_DATA_DIR="$DATA" HOME="$DATA"
nohup /sbin/runsv "$SVC" </dev/null >"$RUN/log.pipe" 2>&1 9>&- &
pid=$!
birth=$(awk '{print $22}' "/proc/$pid/stat") || die "launch failed"
echo "$pid $birth" >"$RUN/pid"
for n in {1..35};do
    kill -0 "$pid" 2>/dev/null && kill -0 "$logger_pid" 2>/dev/null || break
    if test -e "$LOG/current" && report;then
        exit 0
    fi
    sleep .4
done
if ! kill -0 "$logger_pid" 2>/dev/null && test -s "$RUN/logger.err";then
    head -c 512 "$RUN/logger.err" >&2
    echo "CarPlay: logging process exited" >&2
fi
stop
die "standby endpoint unavailable; see $LOG/current"
