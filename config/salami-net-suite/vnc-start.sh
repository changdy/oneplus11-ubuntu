#!/bin/sh
# Supervise Xtigervnc :1 (1920x1080) and its lightweight X11 desktop inside one cgroup.
set -eu
export DISPLAY=:1
export HOME="${HOME:-/home/salami}"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/salami-vnc}"

vnc_pid=""
wm_pid=""
cleanup() {
    if [ -n "$wm_pid" ]; then kill "$wm_pid" 2>/dev/null || true; fi
    if [ -n "$vnc_pid" ]; then kill "$vnc_pid" 2>/dev/null || true; fi
    wait 2>/dev/null || true
}
trap cleanup TERM INT EXIT

/usr/bin/Xtigervnc :1 \
    -geometry 1920x1080 \
    -depth 24 \
    -localhost no \
    -rfbport 5901 \
    -SecurityTypes VncAuth \
    -PasswordFile /etc/salami/secrets/vnc.passwd \
    -AlwaysShared \
    -AcceptPointerEvents \
    -AcceptKeyEvents \
    -AcceptCutText \
    -SendCutText \
    -desktop Salami-Desktop &
vnc_pid=$!

i=0
while [ ! -S /tmp/.X11-unix/X1 ]; do
    kill -0 "$vnc_pid" 2>/dev/null || exit 1
    i=$((i + 1))
    [ "$i" -le 50 ] || exit 1
    sleep 0.2
done

/usr/local/lib/salami-net-suite/vnc-xstartup &
wm_pid=$!
wait "$vnc_pid"
