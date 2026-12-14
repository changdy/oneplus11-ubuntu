#!/bin/sh
set -eu
export LC_ALL=C
msg() { printf '<3>MMCHECK %s\n' "$*" > /dev/kmsg; }
trap 'msg "check failed"; journalctl -b -u salami-iris-boot --no-pager -o cat | tail -12 | while read -r m; do msg "$m"; done; systemctl poweroff --no-block' EXIT
cd /
test "$(uname -m)" = aarch64
test "$(cat /proc/1/comm)" = systemd
test "$(findmnt -nro FSTYPE /)" = ext4
test "$(sha256sum /var/lib/dpkg/status | cut -d' ' -f1)" = 1b7506ffd3be60679f5262cea65b3c3572ef84d9c18607bdb4a251a454ad0f4a
sha256sum --strict --quiet -c usr/local/lib/salami-iris-boot/SHA256SUMS
test -x /usr/bin/docker
msg "PASS ext4 real backup, systemd, Docker and installed v3 intact"
dir=/usr/lib/modules/7.3.5-salami-phosh-adsp-rpmh-trial/kernel/drivers
for p in "$dir/gpu/drm/msm/msm.ko" "$dir/media/platform/qcom/iris/qcom-iris.ko"; do
    grep -Fq " $p tmpfs ro," /proc/mounts
done
msg "PASS both drivers are read-only mounts"
systemctl is-active --quiet salami-iris-boot.service
systemctl show salami-iris-boot.service -p ExecStart | grep -qF '/bin/sh /run/salami-boot-modules/iris-stage'
msg "boot $(cat /proc/sys/kernel/random/boot_id)"
test "$(journalctl -b -u salami-iris-boot.service --no-pager -o cat | grep -c 'Salami Iris ready for this boot')" = 1
test "$(systemctl show -p ActiveEnterTimestampMonotonic --value salami-iris-boot.service)" -lt "$(systemctl show -p ExecMainStartTimestampMonotonic --value systemd-udev-trigger.service)"
msg "PASS single stage before udev trigger (only model and project simulated)"
view=/run/salami-iris-udev
for p in boot-id identify wireplumber.env greeter.env conf/wireplumber/wireplumber.conf.d/99-salami-iris.conf gst/libgstcoreelements.so; do test -s "$view/$p"; done
cmp /proc/sys/kernel/random/boot_id "$view/boot-id"
test ! -L "$view/gst/libgstvideo4linux2.so"
test -s /usr/lib/aarch64-linux-gnu/gstreamer-1.0/libgstvideo4linux2.so
cmp /run/udev/rules.d/60-persistent-v4l.rules /usr/local/lib/salami-iris-boot/60-persistent-v4l.rules
msg "PASS WirePlumber, greeter filter and original plugin"
unshare -m --propagation private /bin/sh -eu <<'HELPER'
cp -a /etc/testsys /run/testsys
mount --bind /run/testsys /sys
helper=/run/salami-iris-udev/identify
"$helper" qcom-iris-decoder 0 | grep -q 'Iris Decoder'
"$helper" qcom-iris-encoder 1 | grep -q 'Iris Encoder'
if "$helper" qcom-iris-decoder 1; then exit 1; fi
cp /etc/old-iris-note /sys/module/qcom_iris/notes/.note.gnu.build-id
if "$helper" qcom-iris-decoder 0; then exit 1; fi
HELPER
msg "PASS actual udev helper with simulated sysfs, reject wrong index or stock driver"
msg "finished"
trap - EXIT
sync
systemctl --no-block poweroff
