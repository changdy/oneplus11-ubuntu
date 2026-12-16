#!/bin/sh
# Diskless server probe. No root selection, remote shell or mounted storage.
set -eu
(
    /bin/busybox sleep 180
    echo SERVER_PROBE_RETURN
    /bin/busybox reboot -fn
) &
trap '/bin/busybox reboot -fn' EXIT
export PATH=/bin
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
mount -t tmpfs -o size=128m,nosuid,nodev tmpfs /run
insmod /bin/salami-trial-reset.ko
test -d /sys/module/salami_trial_reset
test "$(uname -r)" = 7.3.5-salami-phosh-adsp-rpmh-trial-server
tr '\000' '\n' < /proc/device-tree/compatible > /run/board
if grep -Fxq oneplus,salami /run/board && grep -Fxq qcom,sm8550 /run/board; then
    test "$(tr -d '\000' < /proc/device-tree/model)" = 'OnePlus 11 (salami)'
    test "$(tr -d '\000' < /proc/device-tree/chosen/fdt-handoff/stock-bootargs)" = oplusboot.prjname=22811
    board=salami
    address=192.168.77.2
elif grep -Fxq linux,dummy-virt /run/board; then
    board=qemu
    address=10.0.2.15
else
    exit 1
fi

mkdir /run/report
cp /etc/build-id /run/report/build-id.txt
echo "READY $board" > /run/report/result.txt
ifconfig lo up
serve() {
    if [ "$board" = salami ]; then
        mount -t configfs configfs /sys/kernel/config
        until /bin/salami-usb-gadget && ifconfig usb0 "$address" netmask 255.255.255.0 up; do sleep 2; done
        cat > /run/udhcpd.conf <<'EOF'
start 192.168.77.10
end 192.168.77.10
interface usb0
option subnet 255.255.255.0
option lease 600
lease_file /run/udhcpd.leases
pidfile /run/udhcpd.pid
EOF
        udhcpd /run/udhcpd.conf
    else
        ifconfig eth0 "$address" netmask 255.255.255.0 up
    fi
    httpd -p "$address:8080" -h /run/report
    echo SERVER_PROBE_HTTP
}
serve &
# Never load the UFS PHY. Fail closed if a disk unexpectedly appears.
test ! -d /sys/module/phy_qcom_qmp_ufs
test ! -e /sys/block/sda
test ! -e /dev/sda
test ! -e /bin/userdata-root
echo 'NO_UFS' >> /run/report/result.txt
mount -t cgroup2 none /sys/fs/cgroup
echo '+cpu +io' > /sys/fs/cgroup/cgroup.subtree_control
tar -xf /payload.tar -C /
mkdir -p /tmp /var/tmp /var/log/samba /var/cache/samba /var/lib/samba/private /run/samba /run/qa /srv/salami
chmod 1777 /tmp /var/tmp
chmod 0700 /run/qa /srv/salami /var/lib/samba/private
chown 1000:1000 /srv/salami
ln -s /run /var/run
ln -s /proc/self/mounts /etc/mtab
hostname salami-probe
while read -r mod; do
    if ! insmod "/modules/$mod"; then echo "module failed $mod"; fi
done < /modules/order
export PATH=/usr/bin:/usr/sbin:/bin
export LD_LIBRARY_PATH=/usr/lib/aarch64-linux-gnu:/usr/lib/aarch64-linux-gnu/samba
export HOME=/run/qa LC_ALL=C
cd /run/qa
/usr/bin/bash /probe/tests.sh || echo SERVER_PROBE_FAILURE
cat /run/report/result.txt
while :; do sleep 180; done
