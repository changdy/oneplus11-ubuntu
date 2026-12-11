#!/bin/sh
# Read a tag via neard on a bus owned by this RAM probe.
nfc_read_tag() (
    set -eu
    adapter=/org/neard/$1
    polls=$2
    tools=${3:-/nci/ndef}
    state=$(mktemp -d /run/salami-nfc-ndef.XXXXXX) || exit 1
    export DBUS_SYSTEM_BUS_ADDRESS=unix:path=$state/bus
    bus=
    neard=
    powered=

    run_tool() {
        program=$1
        shift
        "$tools/ld.so" --library-path "$tools/lib" "$tools/$program" "$@"
    }

    bus_call() {
        object=$1
        method=$2
        shift 2
        run_tool gdbus call --system --timeout 3 --dest org.neard \
            --object-path "$object" --method "$method" "$@" 2>/dev/null
    }

    adapter_get() {
        bus_call "$adapter" org.freedesktop.DBus.Properties.Get org.neard.Adapter "$1"
    }

    power() {
        bus_call "$adapter" org.freedesktop.DBus.Properties.Set org.neard.Adapter Powered "<$1>" >/dev/null &&
            [ "$(adapter_get Powered)" = "(<$1>,)" ]
    }

    # neard exports tag and record paths via ObjectManager. Verify each path
    # against its interface and keep the returned properties off the report.
    child_path() {
        parent=$1
        kind=$2
        case $kind in
            tag) interface=org.neard.Tag ;;
            record) interface=org.neard.Record ;;
            *) return 1 ;;
        esac
        objects=$(bus_call / org.freedesktop.DBus.ObjectManager.GetManagedObjects) || return 1
        paths=$(printf '%s\n' "$objects" | grep -oE "'$parent/$kind[0-9]+':" | tr -d "':")
        for child in $paths; do
            if bus_call "$child" org.freedesktop.DBus.Properties.Get "$interface" Type >/dev/null; then
                printf '%s\n' "$child"
                return 0
            fi
        done
        return 0
    }

    stop_radio() {
        [ -n "$powered" ] || return 0
        shutdown_status=0
        case $(adapter_get Polling) in
            '(<true>,)')
                bus_call "$adapter" org.neard.Adapter.StopPollLoop >/dev/null || shutdown_status=1
                ;;
            '(<false>,)') ;;
            *) shutdown_status=1 ;;
        esac
        if ! active_tag=$(child_path "$adapter" tag); then
            shutdown_status=1
        elif [ -n "$active_tag" ]; then
            if ! bus_call "$active_tag" org.neard.Tag.Deactivate >/dev/null; then
                # A tag removed during shutdown may already have disappeared.
                if ! active_tag=$(child_path "$adapter" tag) || [ -n "$active_tag" ]; then
                    shutdown_status=1
                fi
            fi
        fi
        power false || return 1
        powered=
        if [ "$shutdown_status" -ne 0 ]; then
            printf 'NFC radio off, but polling or tag cleanup could not be confirmed\n'
            return 1
        fi
        printf 'NFC radio off after releasing tags\n'
    }

    stop_process() {
        [ -n "$1" ] || return 0
        kill -TERM "$1" 2>/dev/null || :
        for attempt in 1 2; do
            kill -0 "$1" 2>/dev/null || break
            sleep 1
        done
        kill -KILL "$1" 2>/dev/null || :
        wait "$1" 2>/dev/null || :
    }

    finish() {
        status=$?
        trap - EXIT
        if ! stop_radio; then
            if [ -n "$powered" ]; then
                printf 'NFC could not confirm radio shutdown through neard\n'
            fi
            status=1
        fi
        stop_process "$neard"
        stop_process "$bus"
        rm -f "$state/bus" "$state/dbus.log" "$state/neard.log"
        rmdir "$state" || status=1
        exit "$status"
    }
    trap finish EXIT
    trap 'exit 1' HUP INT TERM

    "$tools/ld.so" --library-path "$tools/lib" "$tools/dbus-daemon" --config-file="$tools/neard-bus.conf" \
        --address="$DBUS_SYSTEM_BUS_ADDRESS" --nofork > "$state/dbus.log" 2>&1 &
    bus=$!
    for attempt in 1 2 3 4 5; do
        [ ! -S "$state/bus" ] || break
        kill -0 "$bus" 2>/dev/null || break
        sleep 1
    done
    if [ ! -S "$state/bus" ]; then
        printf 'NFC private D-Bus did not start\n'
        exit 1
    fi
    "$tools/ld.so" --library-path "$tools/lib" "$tools/neard" --nodaemon \
        --plugin=nfctype1,nfctype2,nfctype3,nfctype4,nfctype5 > "$state/neard.log" 2>&1 &
    neard=$!
    ready=
    for attempt in 1 2 3 4 5; do
        if adapter_get Powered >/dev/null; then ready=1; break; fi
        kill -0 "$neard" 2>/dev/null || break
        sleep 1
    done
    if [ -z "$ready" ]; then
        printf 'NFC neard did not enumerate the selected controller\n'
        exit 1
    fi
    if [ "$(adapter_get Powered)" != '(<false>,)' ] || [ "$(adapter_get Polling)" != '(<false>,)' ]; then
        printf 'NFC controller is already in use or its initial state could not be read\n'
        exit 1
    fi

    powered=1
    if ! power true || ! bus_call "$adapter" org.neard.Adapter.StartPollLoop Initiator >/dev/null; then
        printf 'NFC neard could not start initiator polling\n'
        exit 1
    fi
    printf 'NFC initiator polling acknowledged\n'
    detected=
    decoded=
    read -r uptime _ < /proc/uptime
    deadline=$((${uptime%.*} + polls))
    while :; do
        tag=$(child_path "$adapter" tag) || exit 1
        if [ -n "$tag" ]; then
            detected=1
            record=$(child_path "$tag" record) || record=
            if [ -n "$record" ]; then
                decoded=1
                break
            fi
        fi
        read -r uptime _ < /proc/uptime
        [ "${uptime%.*}" -lt "$deadline" ] || break
        sleep 1
    done
    if [ -n "$decoded" ]; then
        printf 'NFC NDEF record decoded\n'
    elif [ -n "$detected" ]; then
        printf 'NFC tag detected without a decoded NDEF record\n'
    else
        printf 'NFC polling window ended without a target\n'
    fi
    stop_radio || exit 1
)
