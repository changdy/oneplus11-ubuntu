#!/usr/bin/env bash
# Apply the screen-off Wi-Fi settings to an installed Salami Phosh system.
set -euo pipefail

if [[ $EUID != 0 || $# != 1 || ! ${1:-} =~ ^[[:alnum:]][[:alnum:]_.-]*$ ]]; then
    echo 'Usage (as root): keep-wifi-on-screen-off.sh WIFI_INTERFACE' >&2
    exit 2
fi
wifi=$1
if [[ ! -s /etc/salami-userdata-build ]] ||
   ! grep -Fxzq 'oneplus,salami' /sys/firmware/devicetree/base/compatible ||
   [[ $(LC_ALL=C nmcli -g GENERAL.TYPE device show "$wifi") != wifi ]]; then
    echo 'An installed Salami system with the specified Wi-Fi device is required.' >&2
    exit 1
fi

config=/etc/NetworkManager/conf.d/zz-salami-wifi-powersave.conf
if [[ -e $config || -L $config ]]; then
    if [[ -L $config ]] || ! printf '[connection]\nwifi.powersave=2\n' | cmp -s - "$config"; then
        echo "Unexpected existing configuration at $config" >&2
        exit 1
    fi
fi

power=org.gnome.settings-daemon.plugins.power
for account in salami _greetd; do
    entry=$(getent passwd "$account")
    IFS=: read -r _ _ uid _ _ directory _ <<< "$entry"
    [[ -d $directory && $(stat -c %u "$directory") == "$uid" ]]
    runtime=/run/user/$uid
    session=(runuser -u "$account" -- env "HOME=$directory")
    if [[ -S $runtime/bus ]]; then
        session+=("XDG_RUNTIME_DIR=$runtime" "DBUS_SESSION_BUS_ADDRESS=unix:path=$runtime/bus")
    else
        session+=(dbus-run-session --)
    fi
    for key in sleep-inactive-ac-type sleep-inactive-battery-type; do
        "${session[@]}" gsettings set "$power" "$key" nothing
        [[ $("${session[@]}" gsettings get "$power" "$key") == "'nothing'" ]]
    done
done

if [[ ! -e $config ]]; then
    printf '[connection]\nwifi.powersave=2\n' | install -D -m 644 /dev/stdin "$config"
fi
nmcli general reload conf
uuid=$(nmcli -g GENERAL.CON-UUID device show "$wifi")
if [[ $uuid =~ ^[[:xdigit:]-]{36}$ ]]; then
    nmcli connection modify uuid "$uuid" 802-11-wireless.powersave 2
fi
if [[ $(LC_ALL=C iw dev "$wifi" get power_save) != 'Power save: off' ]]; then
    iw dev "$wifi" set power_save off
fi
state=$(LC_ALL=C iw dev "$wifi" get power_save)
printf '%s\n' "$state"
[[ $state == 'Power save: off' ]]
