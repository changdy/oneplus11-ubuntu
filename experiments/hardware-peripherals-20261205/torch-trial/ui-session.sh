#!/bin/bash
set -euo pipefail
test "$(id -un)" = salami
test -n "$XDG_SESSION_ID"
test "$(loginctl show-session "$XDG_SESSION_ID" -p Active --value)" = yes
test "$(loginctl show-session "$XDG_SESSION_ID" -p Seat --value)" = seat0
export XDG_CURRENT_DESKTOP=Phosh:GNOME
export XDG_SESSION_TYPE=wayland
export GDK_BACKEND=wayland
export WLR_BACKENDS=headless
export WLR_HEADLESS_OUTPUTS=1
export WLR_RENDERER=pixman
export WLR_LIBINPUT_NO_DEVICES=1
export PHOC_DEBUG=fake-builtin
export GTK_MODULES=atk-bridge
export G_MESSAGES_DEBUG="phosh-shell phosh-torch-manager"
export WAYLAND_DISPLAY=wayland-torch
export XDG_CONFIG_HOME="$XDG_RUNTIME_DIR/torch-ui-config"
mkdir "$XDG_CONFIG_HOME"
printf 'Fixture seat capabilities before starting Phosh\n'
grep -E '^Cap(Amb|Prm|Eff):' /proc/self/status
if [ -f /fixture/slider-kind ]; then
    export LC_ALL=C
    export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
    systemctl --user set-environment G_MESSAGES_DEBUG=fbd-alert-slider
    systemctl --user start salami-slider-ui.target
    systemctl --user is-active fbd-alert-slider.service
    exec setpriv --inh-caps=-all --ambient-caps=-all /fixture/ui-headless.sh
fi
if [ -f /fixture/setup-sensors-ui.sh ]; then
    export LC_ALL=C
    export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
    export PHOSH_DEBUG=fake-builtin
    export G_MESSAGES_DEBUG="$G_MESSAGES_DEBUG phosh-ambient phosh-rotation-manager phosh-brightness-manager phosh-backlight-sysfs"
    # The real user manager activates dconf with the normal config directory.
    unset XDG_CONFIG_HOME
    exec setpriv --inh-caps=-all --ambient-caps=-all /fixture/ui-headless.sh
fi
if [ -f /fixture/verify-phosh-snapshot.py ]; then
    export LC_ALL=C
    export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
    unset XDG_CONFIG_HOME
    mkdir -p "$HOME/Pictures" "$HOME/Videos" "$HOME/.config"
    printf '%s\n' 'XDG_PICTURES_DIR="$HOME/Pictures"' 'XDG_VIDEOS_DIR="$HOME/Videos"' > "$HOME/.config/user-dirs.dirs"
    dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE GDK_BACKEND
    test -r /dev/media0 && test -w /dev/media0 && test -w /dev/dma_heap/system
    printf 'Snapshot fixture active seat0 user has media and DMA heap access\n'
    exec setpriv --inh-caps=-all --ambient-caps=-all /fixture/ui-headless.sh
fi
exec setpriv --inh-caps=-all --ambient-caps=-all dbus-run-session -- /fixture/ui-headless.sh
