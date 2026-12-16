#!/bin/sh
# Run inside an eight-core virt guest only. Keep /proc/irq live and supply
# the PHB110 identities through a private chroot. Only virtio disks are used.
set -eu
grep -aq linux,dummy-virt /proc/device-tree/compatible
[ "$(cat /sys/devices/system/cpu/online)" = 0-7 ]
[ ! -e /run/salami-irq-test ]
j=/run/salami-irq-test
dt=$j/sys/firmware/devicetree/base
mkdir -p "$j"/bin "$j"/etc "$j"/run/salami-full "$dt"/chosen/fdt-handoff \
    "$j"/sys/devices/system/cpu "$j"/proc/irq
mount -o bind /bin "$j"/bin
cp /etc/phb110-irq "$j"/etc/
touch "$j"/etc/full-modules.tar "$j"/run/salami-full/module.sha256
printf 'oneplus,salami\000qcom,sm8550\000' > "$dt/compatible"
printf 'OnePlus 11 (salami)\000' > "$dt/model"
printf 'oplusboot.prjname=22811\000' > "$dt/chosen/fdt-handoff/stock-bootargs"
cp /sys/devices/system/cpu/online "$j/sys/devices/system/cpu/online"
route() { chroot "$j" /bin/sh /etc/phb110-irq "$1"; }
choose() {
    awk -v a="$1" '$NF == a && $(NF-3) == "GICv3" {
        sub(/:$/, "", $1); print $1; n++
    } END {if (n != 1) exit 1}' /proc/interrupts
}
grep -E 'virtio[0-9]$' /proc/interrupts
r=$(choose virtio0)
u=$(choose virtio1)
map_line() {
    p=$j/proc/irq/$1
    s=$j/sys/kernel/irq/$1
    mkdir -p "$p" "$s"
    echo "$1: $2" >> "$j/proc/interrupts"
    echo "$2" > "$s/actions"
    echo "$3" > "$s/hwirq"
    cp "/sys/kernel/irq/$1/chip_name" "$s/chip_name"
    cp "/sys/kernel/irq/$1/type" "$s/type"
    for file in smp_affinity_list effective_affinity_list; do
        touch "$p/$file"
        mount -o bind "/proc/irq/$1/$file" "$p/$file"
    done
}
map_line "$r" apps_rsc 37
map_line "$u" ufshcd 297
original() {
    for irq in "$r" "$u"; do
        test "$(cat /proc/irq/"$irq"/smp_affinity_list)" = 0-7
        test "$(cat /proc/irq/"$irq"/effective_affinity_list)" = 0
    done
}
reject() {
    if route split; then echo "unexpected success $1"; exit 1; fi
    original
    echo "PASS rejected $1"
}
original
route watch
original
echo '888: apps_rsc' >> "$j/proc/interrupts"
reject duplicate
sed -i '$d' "$j/proc/interrupts"
echo 'ufshcd,shared' > "$j/sys/kernel/irq/$u/actions"
reject shared
echo ufshcd > "$j/sys/kernel/irq/$u/actions"
echo 298 > "$j/sys/kernel/irq/$u/hwirq"
reject wrong-spi
echo 297 > "$j/sys/kernel/irq/$u/hwirq"
echo 0-6 > "$j/sys/devices/system/cpu/online"
reject offline
echo 0-7 > "$j/sys/devices/system/cpu/online"
mv "$dt/model" "$dt/model.good"
echo other > "$dt/model"
reject wrong-board
mv "$dt/model.good" "$dt/model"
echo 3 > "/proc/irq/$u/smp_affinity_list"
if route split; then exit 1; fi
test "$(cat /proc/irq/"$u"/effective_affinity_list)" = 3
test "$(cat /proc/irq/"$r"/smp_affinity_list)" = 0-7
echo 0-7 > "/proc/irq/$u/smp_affinity_list"
echo "PASS custom affinity preserved"
# Return the old CPU on the second readback after both real writes.
echo 0 > "$j/stale"
mount -o bind "$j/stale" "$j/proc/irq/$u/effective_affinity_list"
reject stale
umount "$j/proc/irq/$u/effective_affinity_list"
route split
count() { cut -d, -f "$2" "/sys/kernel/irq/$1/per_cpu_count"; }
r0=$(count "$r" 2)
u0=$(count "$u" 3)
for disk in vda vdb vdc vdd vde vdf; do
    dd if="/dev/$disk" of=/dev/null bs=4096 count=32 iflag=direct
done
r1=$(count "$r" 2)
u1=$(count "$u" 3)
test "$r1" -gt "$r0"
test "$u1" -gt "$u0"
echo "PASS GICv3 routed virtio0 to CPU1 ($r0->$r1) and virtio1 to CPU2 ($u0->$u1)"
echo 0-7 > "/proc/irq/$u/smp_affinity_list"
echo 0-7 > "/proc/irq/$r/smp_affinity_list"
original
echo "PASS GICv3 routes restored"
