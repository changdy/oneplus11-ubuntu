#!/usr/bin/env bash
set -euo pipefail

root=${1:?mmdebstrap root}
work=${SALAMI_BUILD_WORK:?}
kernel=${SALAMI_BUILD_KERNEL:?}
reference=$work/reference
device=$reference/rootfs/salami-device
hash=$(<"${SALAMI_PASSWORD_HASH_FILE:?}")
# Accept a single SHA-512 crypt hash without a username or delimited fields.
if [[ ! $hash =~ ^\$6\$(rounds=[0-9]+\$)?[./A-Za-z0-9]{1,16}\$[./A-Za-z0-9]{86}$ ]]; then
    echo 'Expected an openssl passwd -6 hash in SALAMI_PASSWORD_HASH_FILE.' >&2
    exit 2
fi
[[ $root != / && -f $root/etc/debian_version ]]

install -m 644 "$kernel" "$root/tmp/salami-kernel.deb"
chroot "$root" apt-get -o Dpkg::Use-Pty=0 install -y --no-install-recommends /tmp/salami-kernel.deb
rm "$root/tmp/salami-kernel.deb"

printf 'salami-phosh\n' > "$root/etc/hostname"
cat > "$root/etc/hosts" <<'EOF'
127.0.0.1 localhost
127.0.1.1 salami-phosh
::1 localhost ip6-localhost ip6-loopback
EOF
printf 'Ubuntu 26.04 LTS ARM64 / Salami Phosh USB\n' > "$root/etc/salami-phosh-release"
printf 'LANG=C.UTF-8\n' > "$root/etc/default/locale"
: > "$root/etc/machine-id"

chroot "$root" useradd -m -u 1000 -G sudo -s /bin/bash salami
printf 'salami:%s\n' "$hash" | chroot "$root" chpasswd -e
unset hash
chroot "$root" passwd -l root

# Reuse board assets and explicit read-only firmware import. Skip the upstream
# GNOME extensions, debug shell and slot-success service in a temporary system.
for file in \
    etc/modprobe.d/salami-refresh.conf \
    usr/lib/environment.d/50-salami-llvm-host-cpu.conf \
    usr/lib/udev/rules.d/99-salami-desktop-volumes.rules \
    usr/lib/systemd/system/salami-import-gpu-firmware.service \
    usr/share/alsa/ucm2/OnePlus/salami/HiFi.conf; do
    install -D -m 644 "$device/$file" "$root/$file"
done
cp -a "$device/usr/share/alsa/ucm2/conf.d" "$root/usr/share/alsa/ucm2/"
for file in import-gpu-firmware wifi-board; do
    install -D -m 755 "$device/usr/lib/salami/$file" "$root/usr/lib/salami/$file"
done
aarch64-linux-gnu-gcc -O2 -ffreestanding -nostdlib -shared -fPIC -Wl,-z,noexecstack \
    -o "$root/usr/lib/salami/libllvm-host-cpu.so" "$reference/rootfs/llvm-host-cpu.c"
chmod 644 "$root/usr/lib/salami/libllvm-host-cpu.so"
chroot "$root" /usr/lib/salami/wifi-board

topology=$root/usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin
install -d "$(dirname "$topology")"
m4 -I "$reference/audio" -I "$work/audioreach-topology" "$reference/audio/salamisnd.m4" > "$work/salamisnd.conf"
alsatplg -c "$work/salamisnd.conf" -o "$topology"
chmod 644 "$topology"

install -d "$root/etc/systemd/system/greetd.service.d"
cat > "$root/etc/systemd/system/greetd.service.d/50-salami-firmware.conf" <<'EOF'
[Unit]
Wants=salami-import-gpu-firmware.service
After=salami-import-gpu-firmware.service
EOF
systemctl --root="$root" enable greetd.service NetworkManager.service systemd-resolved.service \
    bluetooth.service salami-import-gpu-firmware.service
systemctl --root="$root" set-default graphical.target
systemctl --root="$root" mask systemd-firstboot.service
