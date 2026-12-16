#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Embedded in explicit PHB110 IRQ trials only. Run before udev, never on a live root.
set -eu
mode=$1
case "$mode" in watch|split) ;; *) exit 2 ;; esac
dt=/sys/firmware/devicetree/base
printf 'oneplus,salami\000qcom,sm8550\000' | cmp -s - "$dt/compatible"
printf 'OnePlus 11 (salami)\000' | cmp -s - "$dt/model"
printf 'oplusboot.prjname=22811\000' | cmp -s - "$dt/chosen/fdt-handoff/stock-bootargs"
[ "$(cat /sys/devices/system/cpu/online)" = 0-7 ]
[ ! -e /sys/module/msm ]
[ -e /etc/full-modules.tar ] && [ -f /run/salami-full/module.sha256 ] || exit 1

# Resolve Linux IRQ numbers anew. Only accept one non-shared level SPI for
# each device and the unmodified boot policy on this eight-core board.
find_line() {
    awk -v action="$1" '
        $NF == action && $1 ~ /^[0-9]+:$/ { n++; irq=$1 }
        END { if (n != 1) exit 1; sub(/:$/, "", irq); print irq }
    ' /proc/interrupts
}
verify_line() {
    dir=/sys/kernel/irq/$1
    [ "$(cat "$dir/actions")" = "$2" ] &&
        [ "$(cat "$dir/chip_name")" = GICv3 ] &&
        [ "$(cat "$dir/type")" = level ] &&
        [ "$(cat "$dir/hwirq")" = "$3" ]
}
route_is() {
    [ "$(cat /proc/irq/"$1"/smp_affinity_list)" = "$2" ] &&
        [ "$(cat /proc/irq/"$1"/effective_affinity_list)" = "$3" ]
}
set_route() {
    printf '%s\n' "$2" > "/proc/irq/$1/smp_affinity_list" && route_is "$1" "$2" "$3"
}
snapshot() {
    echo "PHB110 IRQ $mode $1"
    awk -v a="$rsc:" -v b="$ufs:" '$1 == a || $1 == b' /proc/interrupts
    for irq in "$rsc" "$ufs"; do
        echo "irq=$irq requested=$(cat /proc/irq/"$irq"/smp_affinity_list) effective=$(cat /proc/irq/"$irq"/effective_affinity_list)"
    done
}
rsc=$(find_line apps_rsc)
ufs=$(find_line ufshcd)
[ "$rsc" != "$ufs" ]
verify_line "$rsc" apps_rsc 37
verify_line "$ufs" ufshcd 297
snapshot before
[ "$mode" = split ] || exit 0
route_is "$rsc" 0-7 0
route_is "$ufs" 0-7 0

# No IRQ disable, synthetic TX completion, slot release or global policy change.
# Roll back even if the write worked but the effective affinity did not follow.
undo=
rollback() {
    for irq in $undo; do
        set_route "$irq" 0-7 0 || echo "PHB110 IRQ restore failed irq=$irq"
    done
    snapshot rollback
}
trap rollback EXIT
trap 'exit 1' HUP INT TERM
undo=$rsc
set_route "$rsc" 1 1
undo="$ufs $rsc"
set_route "$ufs" 2 2
route_is "$rsc" 1 1
snapshot after
trap - EXIT HUP INT TERM
