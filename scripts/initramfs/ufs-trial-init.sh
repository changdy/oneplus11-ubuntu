#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Both the stock-layout survey and the Linux trial keep every UFS LUN read-only.
set -eu
bb=/bin/busybox
recover() {
    if [ -x /bin/salami-fastboot ]; then /bin/salami-fastboot; fi
    /bin/busybox reboot -f -n
}
trap recover EXIT
timeout=180
[ ! -e /bin/install-userdata ] || timeout=1200
( "$bb" sleep "$timeout"; recover ) &
timer=$!
export PATH=/bin
"$bb" --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
mount -t tmpfs -o mode=0755,size=512m tmpfs /run
mkdir -p /run/evidence /run/luns
cp /etc/build-id /run/evidence/build-id.txt
report() {
    echo "UFS-TRIAL $*" >> /run/evidence/report.txt
    echo "UFS-TRIAL $*" > /dev/console
}
compatible() { tr '\000' '\n' </proc/device-tree/compatible | grep -Fxq "$1"; }
if compatible oneplus,salami && compatible qcom,sm8550; then
    board=salami
elif compatible linux,dummy-virt; then
    board=qemu
else
    report "REJECT unsupported device tree"
    exit 1
fi

report_network() {
    if [ "$board" = salami ]; then
        mount -t configfs configfs /sys/kernel/config || :
        until /bin/salami-usb-gadget && ifconfig usb0 192.168.77.2 netmask 255.255.255.0 up; do sleep 2; done
        cat >/run/udhcpd.conf <<'EOF'
start 192.168.77.10
end 192.168.77.10
interface usb0
option subnet 255.255.255.0
lease_file /run/udhcpd.leases
pidfile /run/udhcpd.pid
EOF
        udhcpd /run/udhcpd.conf
    else
        ifconfig eth0 192.168.77.2 netmask 255.255.255.0 up
    fi
    httpd -p 192.168.77.2:8080 -h /run/evidence
}
diagnostics() {
    report "$*"
    if [ "$board" = qemu ]; then
        poweroff -f
    else
        {
            for d in /sys/block/sd*; do
                [ -e "$d" ] || continue
                printf '%s ro=%s\n' "$(readlink -f "$d")" "$(cat "$d/ro")"
            done
            dmesg | grep -Ei '1d84000|1d87000|qmp.*ufs|ufs.*(phy|defer)' || :
        } > /run/evidence/ufs-state.txt
        [ ! -e /run/report-online ] && report_network
        if [ -f /bin/install-userdata ]; then
            sleep 30
            /bin/salami-fastboot
        fi
    fi
    while :; do sleep 30; done
}

lun_for() {
    path=$(readlink -f "$1") || return 1
    if [ "$board" = salami ]; then
        case "$path" in */1d84000.ufshc/host*/target*/*/block/sd*) ;; *) return 1;; esac
        scsi=$(readlink -f "$1/device") || return 1
        case "${scsi##*/}" in *:0:0:[0-5]) echo "${scsi##*:}";; *) return 1;; esac
    else
        case "$path" in */virtio*/block/vd*) ;; *) return 1;; esac
        serial=$(cat "$1/serial") || return 1
        case "$serial" in salami-qemu-lun[0-5]) echo "${serial#salami-qemu-lun}";; *) return 1;; esac
    fi
}

if [ -f /bin/salami-trial-reset.ko ]; then
    [ -f /bin/userdata-root ] && [ ! -e /bin/install-userdata ] || diagnostics "REJECT reset outside a RAM trial"
    insmod /bin/salami-trial-reset.ko || diagnostics "REJECT eight-minute reset could not be armed"
fi

# Enumeration order differs between the USB and internal boots.
if [ "$board" = salami ]; then
    # The SM8550 host is built in, but its QMP PHY must bind before it can enumerate LUNs.
    insmod /bin/phy-qcom-qmp-ufs.ko || diagnostics "REJECT UFS PHY module"
fi
for attempt in $(seq 30); do
    count=0
    for node in /sys/block/*; do
        lun=$(lun_for "$node") || continue
        disk=${node##*/}
        if [ -e "/run/luns/$lun" ] && [ "$(cat "/run/luns/$lun")" != "$disk" ]; then
            diagnostics "REJECT duplicate LUN $lun"
        fi
        blockdev --setro "/dev/$disk" && [ "$(blockdev --getro "/dev/$disk")" = 1 ] || diagnostics "REJECT disk protection"
        echo "$disk" >"/run/luns/$lun"
        count=$((count+1))
    done
    [ "$count" != 6 ] || break
    sleep 1
done
[ "$count" = 6 ] || diagnostics "REJECT incomplete LUN inventory"

region_hash() {
    dd if="/dev/$disk" of=/run/gpt-region bs=4096 skip="$1" count="$2" 2>/dev/null || return 1
    [ "$(wc -c </run/gpt-region)" -eq "$(($2*4096))" ] || return 1
    hash=$(sha256sum /run/gpt-region) || return 1
    echo "${hash%% *}"
}
# Enumeration counts disks, not successfully verified GPTs. Validate the
# entire input first, including the terminating LF required by BusyBox read.
[ "$(wc -l < /etc/ufs-layout)" -eq 6 ] && awk '
    /[^0-9a-f ]/ || NF != 9 || $1 !~ /^[0-5]$/ || $1 != NR - 1 { exit 1 }
    {
        for (i = 2; i <= 5; i++) if ($i !~ /^[1-9][0-9]*$/) exit 1
        if ($3 < 2 || $3 > $4 || ($4 + $5) * 8 != $2) exit 1
        for (i = 6; i <= 9; i++) if (length($i) != 64 || $i ~ /[^0-9a-f]/) exit 1
    }
    END { if (NR != 6) exit 1 }
' /etc/ufs-layout || diagnostics "REJECT invalid UFS layout"
state=
verified=0
while read -r lun sectors primary backup count stockp stockb trialp trialb; do
    [ "$lun" = "$verified" ] || diagnostics "REJECT unexpected LUN order"
    disk=$(cat "/run/luns/$lun")
    node=/sys/block/$disk
    [ "$(cat "$node/size")" = "$sectors" ] && [ "$(blockdev --getss "/dev/$disk")" = 4096 ] || diagnostics "REJECT LUN $lun geometry"
    for part in "$node"/*/partition; do
        [ -e "$part" ] || continue
        name=${part%/partition}; dev=/dev/${name##*/}
        blockdev --setro "$dev" && [ "$(blockdev --getro "$dev")" = 1 ] || diagnostics "REJECT partition protection"
    done
    ph=$(region_hash 0 "$primary") && bh=$(region_hash "$backup" "$count") || diagnostics "REJECT LUN $lun read"
    if [ "$ph" = "$stockp" ] && [ "$bh" = "$stockb" ]; then
        [ "$lun" != 0 ] || state=stock
    elif [ "$lun" = 0 ] && [ "$ph" = "$trialp" ] && [ "$bh" = "$trialb" ]; then
        state=trial
    else
        diagnostics "REJECT LUN $lun GPT mismatch"
    fi
    report "LUN $lun primary+backup matched disk-ro=1"
    verified=$((verified + 1))
done </etc/ufs-layout
[ "$verified" = 6 ] || diagnostics "REJECT incomplete GPT checks"

# Allow the Ubuntu relative systemd link. Search permission on a directory
# also satisfies -x, so check the resolved file before cancelling recovery.
valid_init() {
    target=$(readlink -f "$1/sbin/init") || return 1
    case "$target" in
        "$1"/*) [ -f "$target" ] && [ -s "$target" ] && [ -x "$target" ] ;;
        *) return 1 ;;
    esac
}

if [ -f /bin/userdata-root ]; then
    . /bin/userdata-root
    diagnostics "REJECT userdata handoff returned"
fi
[ "$state" != stock ] || diagnostics "STOCK verified six LUNs; no internal Linux root"
[ "$state" = trial ] || diagnostics "REJECT unknown layout"

disk=$(cat /run/luns/0)
part=
for p in "/sys/block/$disk"/*/partition; do
    [ -e "$p" ] && [ "$(cat "$p")" = 15 ] || continue
    part=${p%/partition}
done
[ -n "$part" ] && grep -Fxq PARTNAME=linux_root "$part/uevent" &&
    [ "$(cat "$part/start")" = 856283136 ] && [ "$(cat "$part/size")" = 134217728 ] || diagnostics "REJECT kernel partition bounds"
root=/dev/${part##*/}
[ "$(blockdev --getro "$root")" = 1 ] || diagnostics "REJECT target writable"
mkdir -p /run/salami-trial/lower /run/salami-trial/upper /run/salami-trial/work /newroot
lower=/run/salami-trial/lower
mount -t ext4 -o ro,noload "$root" "$lower" || diagnostics "REJECT ext4"
[ -r "$lower/etc/salami-phosh-release" ] && valid_init "$lower" &&
    [ "$(cat "$lower/etc/salami-internal-root" 2>/dev/null)" = "phb110-cos15-ro-v1" ] || diagnostics "REJECT root marker"
insmod /bin/overlay.ko || diagnostics "REJECT overlay module"
mount -t overlay -o "lowerdir=$lower,upperdir=/run/salami-trial/upper,workdir=/run/salami-trial/work" overlay /newroot ||
    diagnostics "REJECT overlay mount"
valid_init /newroot || diagnostics "REJECT overlay init"
report "ACCEPT $root read-only with volatile Ubuntu overlay"
for m in dev proc sys run; do mount --move "/$m" "/newroot/$m"; done
kill "$timer" || :
exec switch_root /newroot /sbin/init
