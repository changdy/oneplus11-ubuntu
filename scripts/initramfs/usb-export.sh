#!/bin/sh
# Save a RAM diagnostics snapshot to an explicitly prepared external partition.
set -eu
umask 077
evidence=/run/evidence
target=/run/probe-log-media
partition_name=salami_probe_logs
marker_text=salami-probe-logs-v1
mkdir "$target"

export_snapshot() (
    mount -t ext4 -o ro,noload,nodev,nosuid,noexec "/dev/${node##*/}" "$target" || exit 1
    trap 'umount "$target"' EXIT
    [ "$(cat "${path%/*}/diskseq")" = "$sequence" ] || exit 1

    marker=$target/.salami-probe-logs
    [ -f "$marker" ] && [ ! -L "$marker" ] &&
        [ "$(wc -c < "$marker")" -eq "$((${#marker_text} + 1))" ] &&
        [ "$(cat "$marker")" = "$marker_text" ] || exit 1

    # Keep the checked filesystem mounted so a reused device name cannot redirect the write.
    mount -t ext4 -o remount,rw,nodev,nosuid,noexec "$target" || exit 1
    directory=$(mktemp -d "$target/salami-probe.XXXXXX") || exit 1
    for name in build-id.txt uname.txt usb-events.txt usb-state.txt dmesg.txt; do
        cp "$evidence/$name" "$directory/$name" || exit 1
    done
    if [ -s "$evidence/ssc.txt" ]; then
        cp "$evidence/ssc.txt" "$directory/ssc.txt" || exit 1
    fi
    touch "$directory/complete" || exit 1
    umount "$target" || exit 1
    trap - EXIT
    printf 'salami: saved and unmounted USB logs at %s\n' "${directory##*/}" > /dev/kmsg
)

seen=' '
while :; do
    for node in /sys/class/block/*; do
        path=$(readlink -f "$node") || continue
        case "$path" in
            */usb[0-9]*/*) ;;
            *) continue ;;
        esac
        grep -Fqx DEVTYPE=partition "$node/uevent" &&
            grep -Fqx "PARTNAME=$partition_name" "$node/uevent" || continue
        # Wait for the RAM recorder to finish reporting this partition.
        [ -s "$evidence/dmesg.txt" ] && grep -Fqx "$path" "$evidence/usb-state.txt" || continue
        if [ -x /bin/salami-ssc-evidence ] && [ ! -e "$evidence/ssc-complete" ]; then
            continue
        fi
        sequence=$(cat "${path%/*}/diskseq" 2>/dev/null) || continue
        case "$seen" in *" $sequence "*) continue ;; esac
        seen="$seen$sequence "
        if export_snapshot; then
            exit 0
        fi
    done
    sleep 3
done
