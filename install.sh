#!/bin/bash
# One-time upgrade for an existing INFOZ /var installation. No new mounts or OS edits.
set -eu
umask 077
export PATH=/usr/local/bin:/usr/local/sbin:/bin:/usr/sbin:/usr/bin:/sbin
unset LD_PRELOAD LD_LIBRARY_PATH
fail(){ echo "CarPlay: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail "requires the installer account"
cd -- "$(dirname -- "$0")"
B=/var/car-menu/carplay-v5
R=$B/run/before-85
SVC=$B/exec/carplay-app
M=$B/web-apps-merged/carplay.native/http
A=/usr/tesla/UI/assets/web-apps/carplay.native/http
H=$B/web/http
W=$B/exec/carplay-wait
D=$B/exec/carplay-d
HC=$B/web/config
MC=$B/web-apps-merged/carplay.native/config
URL85='export CHROMIUM_CONFIG_STARTING_URL="http://127.0.0.1:29941/?v=8.5"'
action=${1:-install}
case "$action" in install|rollback) ;; *) fail "expected install or rollback";; esac
for path in /var/car-menu "$B" "$B/run" "$B/exec" "$B/start.sh" "$B/check.sh" "$B/stop.sh" "$D" "$W" "$SVC" "$SVC/run" "$B/web" "$HC" "$H" "$B/web-apps-merged" "$B/web-apps-merged/carplay.native" "$MC" "$M"; do
    [ ! -L "$path" ] && [ -e "$path" ] && [ "$(stat -c %u "$path")" = 0 ] &&
      [ -z "$(find "$path" -maxdepth 0 -perm /022 -print)" ] || fail "untrusted or missing path: $path"
done
[ "$M" -ef "$A" ] && [ "$M/index.html" -ef "$A/index.html" ] || fail "active WebApp does not match the existing merged directory"
[ "$MC" -ef "$A/../config" ] || fail "unexpected active WebApp configuration"
[ -f "$H/index.html" ] && [ ! -L "$H/index.html" ] && [ ! -L "$M/index.html" ] || fail "unexpected page layout"
exec 8>"$B/run/upgrade83.lock"
flock -n 8 || fail "upgrade already running"
put(){
    local tmp
    tmp=$(mktemp "$2.tmp.XXXXXX")
    cp "$1" "$tmp" && chmod "$3" "$tmp" && mv -f "$tmp" "$2" || { rm -f "$tmp"; return 1; }
}
stop(){
    /bin/bash "$B/stop.sh" 8>&-
    for n in {1..30}; do
        if ! pgrep -x carplay-d >/dev/null && ! pgrep -x carplay-wait >/dev/null; then return 0; fi
        sleep .2
    done
    fail "prior receiver still running; no files overwritten"
}
restore(){
    [ -d "$R" ] && [ ! -L "$R" ] && [ "$(stat -c %u:%a "$R")" = 0:700 ] || fail "missing backup"
    (cd "$R" && sha256sum -c ORIGINALS)
    stop
    put "$R/carplay-d" "$D" 755
    put "$R/carplay-wait" "$W" 755
    put "$R/run" "$SVC/run" 755
    put "$R/start.sh" "$B/start.sh" 755
    put "$R/check.sh" "$B/check.sh" 755
    put "$R/merged.html" "$M/index.html" 644
    put "$R/source.html" "$H/index.html" 644
    put "$R/source.config" "$HC" "$(stat -c %a "$R/source.config")"
    put "$R/merged.config" "$MC" "$(stat -c %a "$R/merged.config")"
    mv "$R" "$R.restored.$$"
    echo "Previous files restored. Starting the previous receiver."
    /bin/bash "$B/start.sh" 8>&-
}
if [ "$action" = rollback ];then restore;exit 0;fi

sha256sum -c SHA256SUMS
/bin/bash -n start.sh
/bin/bash -n check.sh
/bin/bash -n exec/carplay-app/run
[ -x /sbin/runsv ] || fail "missing runsv"
[ -x "$D" ] && [ -x "$W" ] && [ -x "$SVC/run" ] || fail "existing installation is not active"
if [ -d "$R" ] && [ ! -L "$R" ] &&
    (cd "$B" && sha256sum -c - >/dev/null 2>&1) <SHA256SUMS &&
    grep -Fxq "$URL85" "$HC" && grep -Fxq "$URL85" "$MC" &&
    [ "$(sha256sum "$H/index.html" | cut -d' ' -f1)" = "$(sha256sum "$M/index.html" | cut -d' ' -f1)" ]; then
    echo "Already installed. Checking standby."
    /bin/bash "$B/start.sh" 8>&-
    exit 0
fi
[ ! -e "$R" ] && [ ! -L "$R" ] || fail "backup already exists; roll back before re-installing"
[ "$(sha256sum "$W" | cut -d' ' -f1)" = 001725f3a8ce1bcc125514be4f25d36b6d6a59c6b9a992c3375d6536b8899c36 ] || fail "expected the 8.4 launcher"
case "$(sha256sum "$D" | cut -d' ' -f1)" in
    49b7ab9684fede170e41caf78f419a2fbb88f52d2051905cc3dc41b3fe6566fc|d6bb674234ed64559eae970eabd56e13d161c92297e32845581d363c573d6c2f) ;;
    *) fail "expected the unmodified QCA 8.2 or 8.2.1 receiver from 8.4";;
esac
T=$(mktemp -d "$B/run/.before-85.XXXXXX")
cp -p "$HC" "$T/source.config"
cp -p "$MC" "$T/merged.config"
for cfg in source merged; do
    sed -E 's|^export CHROMIUM_CONFIG_STARTING_URL="http://127[.]0[.]0[.]1:29941/([?]v=[0-9.]+)?"$|'"$URL85"'|' "$T/$cfg.config" >"$T/$cfg.85.config"
    grep -Fxq "$URL85" "$T/$cfg.85.config" || fail "unexpected starting URL in $cfg config"
done
cp "$B/start.sh" "$T/start.sh"
cp "$B/check.sh" "$T/check.sh"
cp "$M/index.html" "$T/merged.html"
cp "$H/index.html" "$T/source.html"
cp "$W" "$T/carplay-wait"
cp "$D" "$T/carplay-d"
cp "$SVC/run" "$T/run"
(cd "$T" && sha256sum ./* > ORIGINALS)
# Reserve and verify the large executable before stopping the previous service.
staged=$(mktemp "$D.tmp.XXXXXX")
trap 'rm -f "$staged"' EXIT
cp exec/carplay-d "$staged"
chmod 755 "$staged"
[ "$(sha256sum "$staged" | cut -d' ' -f1)" = "$(sha256sum exec/carplay-d | cut -d' ' -f1)" ] || fail "receiver copy failed"
stop
mv "$T" "$R"
recover(){
    rc=$?
    trap - EXIT
    rm -f "$staged"
    if [ "$rc" -ne 0 ]; then echo "Upgrade failed. Attempting rollback." >&2; restore;fi
    exit "$rc"
}
trap recover EXIT
mv -f "$staged" "$D"
put exec/carplay-app/run "$SVC/run" 755
put exec/carplay-wait "$W" 755
put check.sh "$B/check.sh" 755
put start.sh "$B/start.sh" 755
put web/http/index.html "$H/index.html" 644
put web/http/index.html "$M/index.html" 644
put "$R/source.85.config" "$HC" "$(stat -c %a "$R/source.config")"
put "$R/merged.85.config" "$MC" "$(stat -c %a "$R/merged.config")"
(cd "$B" && sha256sum -c -) <SHA256SUMS
[ "$A/index.html" -ef "$M/index.html" ]
[ "$MC" -ef "$A/../config" ] && grep -Fxq "$URL85" "$MC" || fail "WebApp URL update failed"
/bin/bash "$B/start.sh" 8>&-
trap - EXIT
echo "CarPlay 8.5 installed. Close and reopen the app, then tap Start CarPlay."
