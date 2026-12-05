#!/bin/sh
# Keep the radio check independent of USB gadget setup and the recovery timer.
set -eu
cd /run/evidence
echo 'salami: collecting WCN7850 radio diagnostics' > /dev/kmsg

bluetooth_status=not-enumerated
for attempt in $(seq 1 25); do
    # Only try to power on a controller bound to the Salami Qualcomm UART driver.
    if [ "$bluetooth_status" = not-enumerated ]; then
        for hci in /sys/class/bluetooth/hci[0-9]*; do
            [ -d "$hci" ] || continue
            driver=$(readlink -f "$hci/device/driver" 2>/dev/null) || continue
            [ "${driver##*/}" = hci_uart_qca ] || continue
            name=${hci##*/}
            bluetooth_status=$name:power-on-failed
            if result=$(timeout 12 /bin/salami-hci-up "${name#hci}" 2>&1); then
                bluetooth_status=$name:powered-on
            elif [ -n "$result" ]; then
                printf 'salami: %s: %s\n' "$name" "$result" > /dev/kmsg
            fi
            break
        done
    fi

    {
        read -r uptime _ < /proc/uptime
        printf 'uptime_seconds=%s\nbluetooth=%s\n' "$uptime" "$bluetooth_status"
        wifi_status=not-enumerated
        for pci in /sys/bus/pci/devices/*; do
            [ -r "$pci/vendor" ] && [ "$(cat "$pci/vendor")" = 0x17cb ] &&
                [ "$(cat "$pci/device")" = 0x1107 ] || continue
            wifi_status=pci-enumerated
            printf 'wifi_pci=%s\n' "${pci##*/}"
            if [ -L "$pci/driver" ]; then
                driver=$(readlink "$pci/driver")
                printf 'wifi_driver=%s\n' "${driver##*/}"
                wifi_status=driver-bound
            fi
            for net in "$pci"/net/*; do
                [ -d "$net/phy80211" ] || continue
                printf 'wifi_netdev=%s\n' "${net##*/}"
                wifi_status=netdev-registered
            done
        done
        printf 'wifi=%s\n' "$wifi_status"
    } > radio-state.next
    mv -f radio-state.next radio-state.txt
    sleep 3
done
echo "salami: radio status: Wi-Fi $wifi_status; Bluetooth $bluetooth_status" > /dev/kmsg
