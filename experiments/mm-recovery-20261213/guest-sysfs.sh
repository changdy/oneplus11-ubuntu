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
s=$d/etc/testsys
parent=$s/devices/platform/soc@0/aa00000.video-codec/driver
mkdir -p "$s/firmware/devicetree" "$s/module/qcom_iris/notes" "$parent"
printf 'OnePlus 11 (salami)\000' > "$d/etc/fixture/model"
cp -a "$d/etc/fixture" "$s/firmware/devicetree/base"
ln -s /sys/module/qcom_iris "$parent/module"
aarch64-linux-gnu-objcopy --dump-section .note.gnu.build-id="$s/module/qcom_iris/notes/.note.gnu.build-id" build/regression-20261212/pair-mdss-1/candidate/qcom-iris.ko "$lab/note-test"
aarch64-linux-gnu-objcopy --dump-section .note.gnu.build-id="$d/etc/old-iris-note" "$d/usr/lib/modules/7.3.5-salami-phosh-adsp-rpmh-trial/kernel/drivers/media/platform/qcom/iris/qcom-iris.ko" "$lab/note-test"
od -An -v -tx1 "$s/module/qcom_iris/notes/.note.gnu.build-id" "$d/etc/old-iris-note"
umount "$d"
trap - EXIT
e2fsck -fn "$lab/control.ext4"
