#!/usr/bin/bash
set -euo pipefail

work=/run/salami-screenshot-fixture
compositor=
finish() {
    local status=$?
    if (( status != 0 )); then printf '%s\n' "$status" > "$work/session-failed"; fi
    if [[ -n $compositor ]]; then kill "$compositor" 2>/dev/null || :; fi
}
trap finish EXIT

test "$(id -un)" = salami
test "$(loginctl show-session "$XDG_SESSION_ID" -p Active --value)" = yes
test "$(loginctl show-session "$XDG_SESSION_ID" -p Seat --value)" = seat0
export XDG_CURRENT_DESKTOP=Phosh:GNOME XDG_SESSION_TYPE=wayland GDK_BACKEND=wayland
export WLR_BACKENDS=headless,libinput WLR_HEADLESS_OUTPUTS=1 WLR_RENDERER=pixman
export PHOC_DEBUG=fake-builtin WAYLAND_DISPLAY=wayland-salami-chord
export G_MESSAGES_DEBUG='phosh-shell phosh-screen-saver-manager phosh-screenshot-manager phoc-input-device'
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
mkdir -p "$HOME/Pictures" "$HOME/.config"
printf '%s\n' 'XDG_PICTURES_DIR="$HOME/Pictures"' > "$HOME/.config/user-dirs.dirs"
gsettings get org.gnome.shell.keybindings screenshot
gsettings set org.gnome.desktop.background picture-options none
log=$work/phosh.log
timeout 15 setpriv --inh-caps=-all --ambient-caps=-all \
    bwrap --unshare-all --ro-bind / / /usr/bin/true
echo 'Bubblewrap session check passed'
setpriv --inh-caps=-all --ambient-caps=-all \
    phoc --no-xwayland -C /fixture/phoc-headless.ini --socket "$WAYLAND_DISPLAY" \
    --exec '/usr/libexec/phosh --unlocked' > "$log" 2>&1 &
compositor=$!
for attempt in {1..140}; do
    kill -0 "$compositor"
    if grep -q 'Phosh ready after' "$log" && grep -q 'Acquired name org.gnome.Shell.Screenshot' "$log"; then
        touch "$work/ready"
        break
    fi
    sleep 0.5
done
test -e "$work/ready"
wait "$compositor"
