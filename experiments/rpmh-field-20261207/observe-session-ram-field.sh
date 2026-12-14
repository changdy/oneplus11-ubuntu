#!/bin/sh
set -eu

test "$(id -u)" = 0
expected=${1:-rpmh-ram-20261207T131056Z}
test "$(cat /run/salami-userdata-trial/boot-id)" = "$expected"
printf '<6>SALAMI_FIELD_TRIAL_READY %s\n' "$expected" >/dev/kmsg
uname -r
findmnt -rn -o SOURCE,FSTYPE,OPTIONS /
findmnt -rn -o SOURCE,FSTYPE,OPTIONS /run/salami-userdata-trial/lower
sha256sum /usr/libexec/gnome-session-init-worker
sha256sum /run/salami-userdata-trial/lower/usr/libexec/gnome-session-init-worker
for record in /run/luns/[0-5]; do
    disk=$(cat "$record")
    ro=$(blockdev --getro "/dev/$disk")
    printf 'LUN=%s device=%s ro=%s\n' "${record##*/}" "$disk" "$ro"
    test "$ro" = 1
done
cat /proc/sys/kernel/hung_task_timeout_secs /proc/sys/kernel/printk
systemctl show salami-rpmh-trial-return.timer -p ActiveState -p NextElapseUSecMonotonic
printf '\n=== DISPLAY HANDOFF ===\n'
dmesg --color=never | grep -Ei '15000000.iommu|cbfrsynra|mdss|adreno|ramoops' | tail -45 || :

rpmh_recorded=no
for sample in $(seq 1 80); do
    read -r uptime rest </proc/uptime
    printf '\n=== sample=%s uptime=%s ===\n' "$sample" "$uptime"
    session=$(loginctl show-seat seat0 -p ActiveSession --value) || session=
    if [ -n "$session" ]; then
        loginctl show-session "$session" -p Class -p Type -p State -p LockedHint || :
    fi
    ps -e -o stat=,comm=,wchan= | awk '$2 == "phoc" || $2 == "phosh" || $2 == "phrog" || $1 ~ /^D/ {print}' || :
    awk '/(apps_rsc|ufshcd|msm-kms|gsi)$/ {print}' /proc/interrupts
    kernel_log=$(dmesg --color=never)
    if [ "$rpmh_recorded" = no ] && printf '%s\n' "$kernel_log" | grep -q 'TCS wait exceeded'; then
        printf '\n=== RPMH SLOT REGISTERS ===\n'
        printf '%s\n' "$kernel_log" | grep -E 'rpmh .*: (TCS( wait exceeded|=)|waiting cmd=)' || :
        ps -eLo stat=,pid=,tid=,comm=,wchan= | awk '$1 ~ /^D/ {print}' |
            while read -r state pid tid description; do
                printf 'wait pid=%s tid=%s state=%s %s\n' "$pid" "$tid" "$state" "$description"
                cat "/proc/$pid/task/$tid/stack" 2>/dev/null || :
            done
        if printf '%s\n' "$kernel_log" | grep -qE 'rpmh .*: TCS=[0-9]+ control='; then
            rpmh_recorded=yes
        fi
    fi
    printf '%s\n' "$kernel_log" | grep -Ei 'GSI command (stalled|IRQ):|blocked for more than|System is rebooting|Syncing filesystems|Sending SIGTERM|reboot:' | tail -12 || :
    sleep 3
done
