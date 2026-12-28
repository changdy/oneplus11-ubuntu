#!/bin/sh
# RAM-only diagnostic. No storage drivers loaded or block devices mounted.
set -eu
export PATH=/bin
recover() {
    /bin/salami-fastboot || /bin/busybox reboot -f -n
}
trap recover EXIT
( /bin/busybox sleep 180; recover ) &
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
mount -t tmpfs -o size=2m,mode=0700 tmpfs /run
mkdir /run/report
dt=/sys/firmware/devicetree/base
compatible() { tr '\000' '\n' < "$dt/compatible" | grep -Fxq "$1"; }
flags=unknown
if compatible oneplus,salami && compatible qcom,sm8550; then
    board=salami
    ip=192.168.77.2
    if [ -e "$dt/chosen/linux,fdt-handoff" ] && [ -r "$dt/chosen/oneplus,stock-gh-presence" ]; then
        hex=$(od -An -tx1 "$dt/chosen/oneplus,stock-gh-presence" | tr -d ' \n')
        case "$hex" in
            0000000[0-7]) flags=$(echo "$hex" | cut -c8) ;;
        esac
    fi
elif compatible linux,dummy-virt; then
    board=qemu
    ip=10.0.2.15
else
    exit 1
fi
notes=$(sha256sum /sys/kernel/notes | cut -d' ' -f1)
printf 'GH-RAM-1 board=%s flags=%s notes=%s\n' "$board" "$flags" "$notes" >/run/report/gh.txt
cat /run/report/gh.txt >/dev/console
if [ -r "$dt/chosen/oneplus,stock-gh-fdt" ]; then
    cp "$dt/chosen/oneplus,stock-gh-fdt" /run/report/hyp.dtb || :
fi
if [ -r "$dt/chosen/oneplus,stock-gh-irq-parent" ]; then
    tr '\000' '\n' < "$dt/chosen/oneplus,stock-gh-irq-parent" > /run/report/irq-parent.txt || :
fi
if [ "$board" = salami ]; then
    mount -t configfs configfs /sys/kernel/config
    until salami-usb-gadget && ifconfig usb0 "$ip" netmask 255.255.255.0 up; do sleep 2; done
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
    ifconfig eth0 "$ip" netmask 255.255.255.0 up
fi
httpd -f -p "$ip:8080" -h /run/report

