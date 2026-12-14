#!/bin/bash
set -euo pipefail
trap 'echo "Graphical fixture failed at line $LINENO: $BASH_COMMAND" >&2' ERR
log=$XDG_RUNTIME_DIR/torch-phosh.log
gsettings set org.gnome.desktop.interface toolkit-accessibility true
if [ -f /fixture/verify-phosh-sensors.py ]; then
    gsettings set org.gnome.settings-daemon.plugins.power ambient-enabled true
    gsettings set org.gnome.settings-daemon.peripherals.touchscreen orientation-lock false
    gsettings set mobi.phosh.shell.brightness auto-brightness-offset 0.0
    for attempt in {1..20}; do
        ambient_enabled=$(gsettings get org.gnome.settings-daemon.plugins.power ambient-enabled)
        if [ "$ambient_enabled" = true ]; then break; fi
        sleep 0.25
    done
    echo "SSC Phosh stored ambient-enabled=$ambient_enabled"
    test "$ambient_enabled" = true
    test "$(gsettings get org.gnome.settings-daemon.peripherals.touchscreen orientation-lock)" = false
fi
grep -E '^Cap(Amb|Prm|Eff):' /proc/self/status
timeout 12 bwrap --unshare-all --ro-bind / / /usr/bin/true
printf 'Bubblewrap namespace smoke test passed in the guest\n'
phoc --no-xwayland -C /fixture/phoc-headless.ini --socket "$WAYLAND_DISPLAY" \
    --exec '/usr/libexec/phosh --unlocked' > "$log" 2>&1 &
compositor=$!

finish() {
    result=$?
    trap - EXIT
    if [ "$result" -ne 0 ]; then
        tail -n 100 "$log"
        if [ ! -f /fixture/verify-phosh-snapshot.py ] && [ ! -f /fixture/ssc-udev-autostart ] &&
            timeout 6 grim "$XDG_RUNTIME_DIR/torch-fixture.png"; then
            printf 'TORCH_FIXTURE_PNG_BEGIN\n'
            base64 -w76 "$XDG_RUNTIME_DIR/torch-fixture.png"
            printf 'TORCH_FIXTURE_PNG_END\n'
        fi
    else
        grep -E 'Found torch device|Setting (torch )?brightness|Disabling torch' "$log"
    fi
    kill "$compositor" 2>/dev/null || :
    wait "$compositor" || :
    exit "$result"
}
trap finish EXIT

for attempt in {1..100}; do
    kill -0 "$compositor"
    if [ -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ] && grep -q 'Phosh ready after' "$log"; then
        break
    fi
    sleep 0.5
done
grep -F 'Phosh ready after' "$log"
if [ -f /fixture/slider-kind ]; then
    python3 /fixture/verify-slider-ui.py
elif [ -f /fixture/verify-phosh-sensors.py ]; then
    python3 /fixture/verify-phosh-sensors.py
elif [ -f /fixture/verify-phosh-camera-portal.py ]; then
    systemctl --user start pipewire.service wireplumber.service xdg-desktop-portal.service
    timeout 220s python3 /fixture/verify-phosh-camera-portal.py
elif [ -f /fixture/verify-phosh-snapshot.py ]; then
    systemctl --user start pipewire.service wireplumber.service xdg-desktop-portal.service
    gsettings set org.gnome.Snapshot last-camera-id 'Sensor B'
    python3 /fixture/verify-phosh-snapshot.py
elif [ -f /fixture/verify-phosh-haptic.py ]; then
    python3 /fixture/verify-phosh-haptic.py
else
    python3 /fixture/activate-torch.py
fi
grep -F "Found torch device 'white:flash'" "$log"
