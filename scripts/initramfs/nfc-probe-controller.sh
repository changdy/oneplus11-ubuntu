#!/bin/sh
# Run a bounded NFC controller test once the caller has identified its I2C client.

nfc_probe_controller() (
    set -eu
    umask 077
    client=$(readlink -f "$1") || exit 1
    poll_seconds=$2
    active=
    controller=
    loaded=
    transcript=$(mktemp /run/nfc-probe.XXXXXX) || exit 1

    nfctool() {
        limit=$1
        shift
        /bin/busybox timeout -k 2 "$limit" /nci/ld.so --library-path /nci/lib \
            /nci/nfctool -d "$controller" "$@"
    }

    cleanup() {
        status=${1:-$?}
        trap - EXIT
        if [ -n "$active" ]; then
            nfctool 8 --disable > "$transcript" 2>&1 || status=1
        fi
        for module in $loaded; do
            if ! rmmod "$module"; then
                printf 'Could not unload %s\n' "$module"
                status=1
            fi
        done
        rm -f "$transcript"
        if [ -L "$client/driver" ]; then
            printf 'The NFC I2C client still has a driver\n'
            status=1
        fi
        if [ "$status" -eq 0 ]; then
            printf 'NFC modules unloaded\n'
        fi
        exit "$status"
    }
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM

    if [ -L "$client/driver" ]; then
        printf 'The NFC I2C client already has a driver\n'
        exit 1
    fi
    for file in rfkill nfc nci nxp-nci nxp-nci_i2c; do
        insmod "/nci/$file.ko" || exit 1
        module=$(printf '%s' "$file" | tr '-' '_')
        loaded="$module $loaded"
    done

    find_controller() {
        for node in /sys/class/nfc/nfc*; do
            path=$(readlink -f "$node") || continue
            case "$path" in
                "$client"/*) printf '%s\n' "${node##*/}"; return 0 ;;
            esac
        done
        return 1
    }

    for attempt in 1 2 3 4 5 6 7 8 9 10 11 12; do
        controller=$(find_controller) && break
        sleep 1
    done
    if [ -z "$controller" ]; then
        printf 'No NCI controller for the selected I2C client\n'
        exit 1
    fi
    printf 'NCI controller %s registered\n' "$controller"

    if [ -r /nci/nfc-read-tag.sh ]; then
        . /nci/nfc-read-tag.sh
        result=0
        nfc_read_tag "$controller" "$poll_seconds" || result=$?
        cleanup "$result"
    fi

    set_power() {
        nfctool 8 "$1" > "$transcript" 2>&1 || return 1
        if ! grep -Eq "^[[:space:]]*Powered: $2[[:space:]]*$" "$transcript"; then
            printf 'NFC power state did not become %s\n' "$2"
            return 1
        fi
        printf 'NFC power %s\n' "$2"
    }

    active=1
    set_power --enable Yes || exit 1
    poll_status=0
    nfctool "$poll_seconds" --poll=Initiator > "$transcript" 2>&1 || poll_status=$?
    if ! grep -Fq "Start polling on $controller as initiator" "$transcript"; then
        printf 'NFC polling request did not succeed (status %s)\n' "$poll_status"
        exit 1
    fi
    printf 'NFC initiator polling acknowledged\n'
    if grep -Fq "Targets found for $controller" "$transcript"; then
        printf 'NFC target detected\n'
    elif [ "$poll_status" -eq 0 ] || [ "$poll_status" -eq 124 ] ||
         [ "$poll_status" -eq 143 ] || [ "$poll_status" -eq 137 ]; then
        printf 'NFC polling window ended without a target\n'
    else
        printf 'NFC polling ended with status %s and no target\n' "$poll_status"
        exit 1
    fi
    set_power --disable No || exit 1
    active=

    active=1
    set_power --enable Yes || exit 1
    set_power --disable No || exit 1
    active=
    printf 'NFC power cycle repeated successfully\n'
    cleanup
)
