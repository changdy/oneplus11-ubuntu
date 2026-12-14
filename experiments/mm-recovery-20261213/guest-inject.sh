#!/bin/bash
set -euo pipefail
if [[ $1 != --private ]]; then exec unshare -m --propagation private bash "$0" --private; fi
umask 077
lab=/opt/salami-build/mm-recovery-20261213
d=$lab/guest
test "$(realpath "$lab")" = "$lab"
test "$(stat -c %u:%a "$lab")" = 0:700
mount -o loop,nosuid,nodev "$lab/control.ext4" "$d"
trap 'umount "$d"' EXIT
mountpoint -q "$d"
test "$(cat "$d/etc/salami-userdata-build")" = phb110-ubuntu-userdata-20261205T050700Z
install -m 0644 build/mm-recovery-20261213/guest-check.sh "$d/etc/salami-offline-check.sh"
cat > "$d/etc/systemd/system/salami-offline-check.service" <<'UNIT'
[Unit]
Description=QEMU only
DefaultDependencies=no
After=basic.target systemd-udev-trigger.service
Conflicts=shutdown.target
Before=shutdown.target
[Service]
Type=simple
ExecStart=/bin/sh /etc/salami-offline-check.sh
UNIT
chmod 644 "$d/etc/systemd/system/salami-offline-check.service"
ln -s ../salami-offline-check.service "$d/etc/systemd/system/multi-user.target.wants/salami-offline-check.service"
unit=$d/usr/lib/systemd/system/salami-iris-boot.service.d
mkdir "$unit"
mkdir -p "$d/etc/fixture/chosen/fdt-handoff"
printf 'oneplus,salami\000qcom,sm8550\000' > "$d/etc/fixture/compatible"
printf 'oplusboot.prjname=22811\000' > "$d/etc/fixture/chosen/fdt-handoff/stock-bootargs"
printf '%s\n' '[Service]' 'BindReadOnlyPaths=/etc/fixture:/sys/firmware/devicetree/base' > "$unit/10-qemu-only.conf"
chmod 0644 "$unit/10-qemu-only.conf"
umount "$d"
trap - EXIT
e2fsck -fn "$lab/control.ext4"
