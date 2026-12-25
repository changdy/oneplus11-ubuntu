#!/bin/bash
set -euo pipefail
cd /usr/local/libexec/salami-check
if [[ ${1:-} == session ]]; then
    test "$(loginctl show-session "$XDG_SESSION_ID" -p Active --value)" = yes
    export XDG_CURRENT_DESKTOP=Phosh:GNOME XDG_SESSION_TYPE=wayland GDK_BACKEND=wayland
    export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus" WAYLAND_DISPLAY=wayland-ssc
    export WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1
    export PHOC_DEBUG=fake-builtin PHOSH_DEBUG=fake-builtin LC_ALL=C
    test "$(gsettings get org.gnome.settings-daemon.plugins.power ambient-enabled)" = true
    test "$(gsettings get org.gnome.settings-daemon.peripherals.touchscreen orientation-lock)" = false
    echo 'SSC display Phosh defaults OK'
    printf '[output:HEADLESS-1]\nmode = 480x960\nscale = 1\n' > "$XDG_RUNTIME_DIR/display.ini"
    log=$XDG_RUNTIME_DIR/phosh.log
    phoc --no-xwayland -C "$XDG_RUNTIME_DIR/display.ini" --socket "$WAYLAND_DISPLAY" \
        --exec '/usr/libexec/phosh --unlocked' > "$log" 2>&1 &
    pid=$!
    trap 'if (( $? )); then tail -60 "$log"; fi; kill "$pid" || true' EXIT
    for attempt in {1..120}; do
        kill -0 "$pid"
        if grep -q 'Phosh ready after' "$log"; then break; fi
        sleep 0.5
    done
    grep -F 'Phosh ready after' "$log"
    python3 -u verify.py
    exit
fi

finish() {
    if (( $? )); then
        journalctl -b -u iio-sensor-proxy -u ssc-simulator -n 40 --no-pager || true
        echo 'SSC display FAIL'
    fi
    systemctl --no-block poweroff
}
trap finish EXIT
modprobe backlight
insmod fixture.ko
udevadm settle --timeout=15
udevadm info -q property /sys/devices/virtual/misc/fastrpc-adsp | grep -E '^IIO_SENSOR_PROXY_TYPE=.*ssc-light.*ssc-accel'
udevadm info -q property /sys/devices/virtual/misc/fastrpc-adsp | grep -F 'ACCEL_MOUNT_MATRIX=-1, 0, 0; 0, -1, 0; 0, 0, 1'
systemctl start iio-sensor-proxy.service
test "$(systemctl is-active iio-sensor-proxy.service)" = inactive
echo 'SSC display early proxy blocked'
chown salami /usr/lib/python3/dist-packages/ssc_server/data
runuser -u salami -- python3 verify.py --init
systemd-run --unit=ssc-simulator --setenv=PROTOCOL_BUFFERS_PYTHON_IMPLEMENTATION=python \
    --setenv=PYTHONPATH=/usr/lib/python3/dist-packages/ssc_server \
    /usr/bin/python3 -u /usr/libexec/installed-tests/libssc/ssc-server
for attempt in {1..60}; do
    if qrtr-lookup 400 | grep -qE '^ *400 '; then break; fi
    sleep 0.3
done
qrtr-lookup 400 | grep -E '^ *400 '
touch /run/salami-ssc-display.ready
systemctl --no-block start iio-sensor-proxy.service
systemd-run --unit=ssc-session --wait --collect --uid=salami -p PAMName=login \
    -p TTYPath=/dev/tty1 -p StandardInput=tty -p StandardOutput=journal+console -p StandardError=journal+console \
    /usr/bin/setpriv --inh-caps=-all --ambient-caps=-all /bin/bash "$PWD/check" session
echo 'SSC display PASS'
