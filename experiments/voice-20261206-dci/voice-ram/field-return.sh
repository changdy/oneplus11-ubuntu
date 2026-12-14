#!/bin/sh
set -eu

trial=/run/salami-voice-ram
unit=salami-voice-ram-return
build=phb110-voice-ram-20261206T035440Z

verify_trial() {
    [ "$(cat "$trial/boot-id")" = "$build" ] || return 1
    [ "$(findmnt -rn --mountpoint / -o FSTYPE)" = overlay ] || return 1
    [ "$(findmnt -rn --mountpoint /run -o FSTYPE)" = tmpfs ] || return 1
    [ "$(findmnt -rn --mountpoint "$trial/lower" -o FSTYPE)" = ext4 ] || return 1
    case ",$(findmnt -rn --mountpoint "$trial/lower" -o OPTIONS)," in
        *,ro,*) ;;
        *) return 1 ;;
    esac
    seen=,
    for index in 0 1 2 3 4 5; do
        disk=$(cat "/run/luns/$index") || return 1
        case "$disk" in
            ''|*[!a-z]*) return 1 ;;
        esac
        case "$seen" in
            *,"$disk",*) return 1 ;;
        esac
        [ "$(cat "/sys/class/block/$disk/ro")" = 1 ] || return 1
        seen="$seen$disk,"
    done
    mounts=$(findmnt -rn -o SOURCE,FSTYPE,OPTIONS) || return 1
    [ -n "$mounts" ] || return 1
    printf '%s\n' "$mounts" | awk '
        $1 ~ /^\/dev\// || $2 ~ /^(btrfs|ext[234]|exfat|f2fs|ntfs3?|vfat|xfs)$/ {
            if ($3 ~ /(^|,)rw(,|$)/) writable=1
        }
        END { exit writable }
    '
}

case "${1:-}" in
    arm)
        verify_trial
        [ -w /proc/sysrq-trigger ]
        systemctl is-active --quiet "$unit.timer"
        dropin=/run/systemd/system/$unit.service.d
        install -m 700 "$0" "$trial/field-return"
        install -d -m 755 "$dropin"
        cat >"$dropin/95-field-return.conf" <<'UNIT'
[Service]
ExecStart=
ExecStart=/run/salami-voice-ram/field-return run
UNIT
        systemctl daemon-reload
        systemctl is-active --quiet "$unit.timer"
        systemctl show "$unit.service" -p ExecStart --value | grep -Fq /run/salami-voice-ram/field-return
        printf '%s\n' 'FIELD_RETURN: guarded warm reset armed on the existing 180-second timer'
        ;;
    run)
        if verify_trial && [ -w /proc/sysrq-trigger ]; then
            printf '%s\n' 'FIELD_RETURN: temporary root and all six read-only disks verified; resetting'
            printf 'b\n' >/proc/sysrq-trigger
        else
            printf '%s\n' 'FIELD_RETURN: reset guard rejected the live state; requesting orderly reboot'
        fi
        exec /usr/bin/systemctl --no-block reboot
        ;;
    *) exit 2 ;;
esac
