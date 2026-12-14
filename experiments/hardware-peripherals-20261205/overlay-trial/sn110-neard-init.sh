#!/bin/sh
set -eu
export PATH=/bin:/sbin
stage=setup
neard=
bus=

finish() {
    status=$?
    trap - EXIT
    if [ "$status" -eq 0 ]; then
        echo SALAMI_SN110_NDEF_QEMU_PASS
    else
        echo "SALAMI_SN110_NDEF_QEMU_FAIL stage=$stage status=$status"
        if [ -f /run/neard.log ]; then tail -n 85 /run/neard.log; fi
        if [ -f /run/dbus.log ]; then tail -n 12 /run/dbus.log; fi
    fi
    if [ -n "$neard" ]; then kill "$neard" 2>/dev/null || :; fi
    if [ -n "$bus" ]; then kill "$bus" 2>/dev/null || :; fi
    poweroff -f
    sleep 10
}
trap finish EXIT

insmod /fixture/sn110_test_adapter.ko
for module in rfkill nfc nci nxp-nci nxp-nci_i2c; do
    insmod "/nci/$module.ko"
done
client=/sys/bus/i2c/devices/42-0028
test -L "$client/driver"
set -- /sys/class/nfc/nfc*
test "$#" -eq 1 && test -d "$1"
adapter=/org/neard/${1##*/}
controls=/sys/module/sn110_test_adapter/parameters

mkdir -p /run/dbus /tmp /etc
# The RAM boot has no account database. D-Bus EXTERNAL needs a name for UID 0.
printf 'root:x:0:0:root:/root:/bin/sh\n' > /etc/passwd
printf 'root:x:0:\n' > /etc/group
/fixture/ld.so --library-path /fixture/lib /fixture/dbus-daemon --config-file=/fixture/neard-bus.conf \
    --nofork > /run/dbus.log 2>&1 &
bus=$!
for attempt in 1 2 3 4 5 6; do
    if [ -S /run/dbus/system_bus_socket ]; then break; fi
    kill -0 "$bus"
    sleep 1
done
test -S /run/dbus/system_bus_socket
/fixture/ld.so --library-path /fixture/lib /fixture/neard --nodaemon --debug > /run/neard.log 2>&1 &
neard=$!

call_neard() {
    object=$1
    method=$2
    shift 2
    /fixture/ld.so --library-path /fixture/lib /fixture/gdbus call --system --timeout 5 \
        --dest org.neard --object-path "$object" --method "$method" "$@"
}

objects() {
    call_neard / org.freedesktop.DBus.ObjectManager.GetManagedObjects
}

adapter_get() {
    call_neard "$adapter" org.freedesktop.DBus.Properties.Get org.neard.Adapter "$1"
}

power() {
    call_neard "$adapter" org.freedesktop.DBus.Properties.Set org.neard.Adapter Powered "<$1>"
    adapter_get Powered | grep -F "<$1>"
}

stage=daemon
for attempt in 1 2 3 4 5 6 7 8; do
    if objects 2>/dev/null | grep -F "$adapter"; then break; fi
    kill -0 "$neard"
    sleep 1
done
objects | grep -F 'org.neard.Adapter' | grep -F "$adapter"
echo 'NFC neard enumerated the candidate SN110T driver'

stage=no-tag
power true
call_neard "$adapter" org.neard.Adapter.StartPollLoop Initiator
adapter_get Polling | grep -F '<true>'
sleep 2
if objects | grep -Fq 'org.neard.Tag'; then exit 1; fi
test "$(cat "$controls/ndef_reads")" -eq 0
call_neard "$adapter" org.neard.Adapter.StopPollLoop
adapter_get Polling | grep -F '<false>'
power false
echo 'NFC neard completed the no-tag control without reading any NDEF data'

stage=tag-read
printf 'Y\n' > "$controls/tag_present"
for cycle in 1 2; do
    power true
    call_neard "$adapter" org.neard.Adapter.StartPollLoop Initiator
    for attempt in 1 2 3 4 5 6 7 8; do
        if objects | grep -Fq "'Representation': <'Salami NFC test'>"; then break; fi
        sleep 1
    done
    found=$(objects)
    printf '%s\n' "$found"
    for property in "'Representation': <'Salami NFC test'>" "'Encoding': <'UTF-8'>" \
                    "'Language': <'en'>" "'Type': <'Type 4A'>" "'Protocol': <'ISO-DEP'>" \
                    "'ReadOnly': <true>"; do
        printf '%s\n' "$found" | grep -Fq "$property"
    done
    test "$(cat "$controls/ndef_reads")" -eq "$cycle"
    echo "NFC neard read the Type 4 NDEF text on power cycle $cycle"
    tag=$(printf '%s\n' "$found" | grep -oE "$adapter/tag[0-9]+" | head -n 1)
    test -n "$tag"
    call_neard "$tag" org.neard.Tag.Deactivate
    for attempt in 1 2 3 4 5; do
        if ! objects | grep -Fq 'org.neard.Record'; then break; fi
        sleep 1
    done
    if objects | grep -Fq 'org.neard.Record'; then exit 1; fi
    power false
    set -- $(cat "$controls/status")
    test "$1 $2 $3" = '0 1 0'
    echo "NFC neard released the tag and powered off with VEN low and IRQ masked on cycle $cycle"
done

stage=cleanup
rmmod nxp-nci_i2c nxp-nci nci nfc
test ! -L "$client/driver"
rmmod sn110_test_adapter
test ! -e "$client"
