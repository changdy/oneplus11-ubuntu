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

project=$(cd -- "$(dirname -- "$0")/.." && pwd)
# Use the build host's resolver until build-rootfs.sh sets the boot-time symlink.
rm -f -- "$root/etc/resolv.conf"
install -m 644 -- /etc/resolv.conf "$root/etc/resolv.conf"
bash "$project/scripts/install-phosh-apps.sh" "$root"
if grep -Fxq 'ExecStart=/usr/bin/gnome-calls --daemon' \
    "$root/usr/lib/systemd/user/calls-daemon.service" &&
    grep -Fxq 'Exec=/usr/bin/gnome-calls --gapplication-service' \
    "$root/usr/share/dbus-1/services/org.gnome.Calls.service"; then
    install -D -m 644 "$project/config/salami-calls-session.conf" \
        "$root/etc/systemd/user/calls-daemon.service.d/65-salami.conf"
fi
if [[ -f $root/usr/lib/systemd/user/mobi.phosh.OSK.service ]]; then
    install -D -m 644 "$project/config/salami-stevia-session.conf" \
        "$root/etc/systemd/user/mobi.phosh.OSK.service.d/65-salami.conf"
fi
install -D -m 644 "$project/config/salami-network-shutdown.conf" \
    "$root/etc/systemd/system/NetworkManager.service.d/65-salami-modem-order.conf"
install -D -m 644 "$project/config/salami-81voltd.conf" \
    "$root/etc/systemd/system/81voltd.service.d/65-salami.conf"
install -D -m 755 "$project/scripts/check-salami-ims.py" "$root/usr/lib/salami/check-ims"
install -D -m 644 "$project/config/80-salami-charge-limit.rules" \
    "$root/usr/lib/udev/rules.d/80-salami-charge-limit.rules"
# UPower 1.91 reads an exact single byte. Preserve an existing opt-out.
limit_state="$root/var/lib/upower/charging-threshold-status"
if [[ ! -e $limit_state && ! -L $limit_state ]]; then
    install -d -m 755 "$root/var/lib/upower"
    printf '1' > "$limit_state"
fi
install -D -m 644 "$project/config/70-salami-feedbackd.rules" \
    "$root/usr/lib/udev/rules.d/70-salami-feedbackd.rules"
install -D -m 644 "$project/config/70-salami-camera.rules" \
    "$root/usr/lib/udev/rules.d/70-salami-camera.rules"
install -D -m 644 "$project/config/70-salami-screenshot-keys.rules" \
    "$root/usr/lib/udev/rules.d/70-salami-screenshot-keys.rules"
install -D -m 644 "$project/config/salami-screenshot-keys.service" \
    "$root/usr/lib/systemd/system/salami-screenshot-keys.service"
install -D -m 755 "$project/scripts/salami-screenshot-keys.py" \
    "$root/usr/lib/salami/screenshot-keys"
install -D -m 644 "$project/config/salami-kernel-relay.service" \
    "$root/usr/lib/systemd/system/salami-kernel-relay.service"
install -D -m 755 "$project/scripts/salami-kernel-relay.py" \
    "$root/usr/lib/salami/kernel-relay"
install -d "$root/usr/lib/modules-load.d"
printf 'system_heap\n' > "$root/usr/lib/modules-load.d/salami-camera.conf"
install -m 644 "$project/config/salami-early-bus.conf" \
    "$root/usr/lib/modules-load.d/63-salami-early-bus.conf"
install -m 644 "$project/config/salami-display-clock.conf" \
    "$root/usr/lib/modules-load.d/64-salami-dispcc.conf"
install -m 644 "$project/config/salami-gpu-clock.conf" \
    "$root/usr/lib/modules-load.d/65-salami-gpucc.conf"
systemctl --root="$root" disable 81voltd.service
systemctl --root="$root" add-wants ModemManager.service 81voltd.service

install -d "$root/etc/ssh/sshd_config.d" "$root/etc/systemd/system/sshd-keygen.service.d"
cat > "$root/etc/ssh/sshd_config.d/10-salami.conf" <<'EOF'
AllowUsers salami
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
AuthenticationMethods publickey
EOF
# systemd treats an empty machine-id as an existing installation. The key generator is idempotent.
cat > "$root/etc/systemd/system/sshd-keygen.service.d/50-salami.conf" <<'EOF'
[Unit]
ConditionFirstBoot=
ConditionPathIsReadWrite=/etc/ssh
ConditionPathIsSymbolicLink=!/etc/ssh
EOF
# Package installation creates staging host keys. Generate fresh keys on the device.
rm -f -- "$root"/etc/ssh/ssh_host_*_key{,.pub}
install -D -m 644 "$project/config/salami-early-ssh.service" "$root/etc/systemd/system/ssh.service"
systemctl --root="$root" disable ssh.socket ssh.service
if [[ -n ${SALAMI_SSH_AUTHORIZED_KEYS_FILE:-} ]]; then
    chroot "$root" install -d -o salami -g salami -m 700 /home/salami/.ssh
    install -m 600 -- "$SALAMI_SSH_AUTHORIZED_KEYS_FILE" "$root/home/salami/.ssh/authorized_keys"
    chroot "$root" chown salami:salami /home/salami/.ssh/authorized_keys
    chroot "$root" ssh-keygen -l -f /home/salami/.ssh/authorized_keys >/dev/null
    systemctl --root="$root" enable ssh.service sshd-keygen.service
fi

# Reuse board assets and explicit read-only firmware import. Skip the upstream
# GNOME extensions, debug shell and slot-success service in a temporary system.
for file in \
    etc/modprobe.d/salami-refresh.conf \
    usr/lib/environment.d/50-salami-llvm-host-cpu.conf \
    usr/lib/udev/rules.d/81-salami-bluetooth.rules \
    usr/lib/udev/rules.d/99-salami-desktop-volumes.rules \
    usr/lib/systemd/system/salami-bluetooth-address@.service \
    usr/lib/systemd/system/salami-import-gpu-firmware.service \
    usr/share/alsa/ucm2/OnePlus/salami/HiFi.conf; do
    install -D -m 644 "$device/$file" "$root/$file"
done
cp -a "$device/usr/share/alsa/ucm2/conf.d" "$root/usr/share/alsa/ucm2/"
adsp_path=lib/firmware/qcom/sm8550/oneplus/salami
if [[ -d $work/initramfs/extra/$adsp_path ]]; then
    install -d "$root/usr/$adsp_path"
    install -m 644 -t "$root/usr/$adsp_path" -- "$work/initramfs/extra/$adsp_path/"*
fi
for file in bluetooth-address import-gpu-firmware wifi-board; do
    install -D -m 755 "$device/usr/lib/salami/$file" "$root/usr/lib/salami/$file"
done
# Cover internal UFS disks that register after initramfs has switched root.
cat > "$root/usr/lib/udev/rules.d/60-salami-ufs-read-only.rules" <<'EOF'
ACTION=="add", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", KERNELS=="1d84000.ufshc", ATTR{ro}=="0", RUN+="/usr/sbin/blockdev --setro %N"
EOF
chmod 644 "$root/usr/lib/udev/rules.d/60-salami-ufs-read-only.rules"
aarch64-linux-gnu-gcc -O2 -ffreestanding -nostdlib -shared -fPIC -Wl,-z,noexecstack \
    -o "$root/usr/lib/salami/libllvm-host-cpu.so" "$reference/rootfs/llvm-host-cpu.c"
chmod 644 "$root/usr/lib/salami/libllvm-host-cpu.so"
chroot "$root" /usr/lib/salami/wifi-board

topology=$root/usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin
if [[ -d $work/salami-voice-firmware ]]; then
    install -D -m 644 "$work/salami-voice-firmware/salamisnd-tplg.bin" "$topology"
    for calibration in vcpm-cal-400c.bin vcpm-cal-400d.bin; do
        install -D -m 644 "$work/salami-voice-firmware/salami/$calibration" \
            "$(dirname "$topology")/salami/$calibration"
    done
    install -D -m 755 "$(dirname -- "$0")/salami-voice-audio.py" "$root/usr/lib/salami/voice-audio"
    install -D -m 755 "$project/scripts/observe-salami-outgoing-call.py" "$root/usr/lib/salami/voice-monitor"
    install -D -m 644 "$project/config/salami-voice-router.service" "$root/usr/lib/systemd/system/salami-voice-router.service"
else
    install -d "$(dirname "$topology")"
    m4 -I "$reference/audio" -I "$work/audioreach-topology" "$reference/audio/salamisnd.m4" > "$work/salamisnd.conf"
    alsatplg -c "$work/salamisnd.conf" -o "$topology"
    chmod 644 "$topology"
fi

install -D -m 755 "$(dirname -- "$0")/reprobe-salami-gpu.sh" "$root/usr/lib/salami/reprobe-gpu"
install -D -m 755 "$(dirname -- "$0")/with-salami-render-node.sh" "$root/usr/lib/salami/with-render-node"
aarch64-linux-gnu-gcc -O2 -fPIC -shared -Wall -Wextra -Werror -Wl,-z,relro,-z,now \
    -o "$root/usr/lib/salami/dsi-flip-retry.so" "$project/scripts/salami-dsi-flip-retry.c" -ldl
chmod 644 "$root/usr/lib/salami/dsi-flip-retry.so"
sed -i 's|^command = "/usr/libexec/phrog-greetd-session"$|command = "/usr/lib/salami/with-render-node /usr/libexec/phrog-greetd-session"|' \
    "$root/etc/greetd/phrog.toml"
sed -i 's|^Exec=phosh-session$|Exec=/usr/lib/salami/with-render-node phosh-session|' \
    "$root/usr/share/wayland-sessions/phosh.desktop"
grep -Fxq 'command = "/usr/lib/salami/with-render-node /usr/libexec/phrog-greetd-session"' "$root/etc/greetd/phrog.toml"
grep -Fxq 'Exec=/usr/lib/salami/with-render-node phosh-session' "$root/usr/share/wayland-sessions/phosh.desktop"
cat > "$root/usr/lib/systemd/system/salami-prepare-gpu.service" <<'EOF'
[Unit]
Description=Prepare the Salami Adreno GPU before graphical login
ConditionPathExists=/sys/bus/platform/devices/3da0000.iommu
After=systemd-udev-trigger.service salami-import-gpu-firmware.service
Wants=salami-import-gpu-firmware.service

[Service]
Type=oneshot
ExecStart=/usr/lib/salami/reprobe-gpu
TimeoutStartSec=20s
EOF
install -d "$root/etc/systemd/system/greetd.service.d"
cat > "$root/etc/systemd/system/greetd.service.d/50-salami-firmware.conf" <<'EOF'
[Unit]
Wants=salami-import-gpu-firmware.service salami-prepare-gpu.service
After=salami-import-gpu-firmware.service salami-prepare-gpu.service
EOF
systemctl --root="$root" enable greetd.service NetworkManager.service systemd-resolved.service upower.service \
    bluetooth.service salami-import-gpu-firmware.service salami-kernel-relay.service
systemctl --root="$root" set-default graphical.target
systemctl --root="$root" mask systemd-firstboot.service
