#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 || $EUID != 0 ]]; then
    echo 'Usage (as root): verify-phosh.sh PHOSH_BUILD_DIRECTORY EXISTING_LOG_DIRECTORY' >&2
    exit 2
fi
if [[ $(uname -m) != aarch64 ]] && ! grep -q '^flags:.*F' /proc/sys/fs/binfmt_misc/qemu-aarch64; then
    echo 'Enable qemu-aarch64 binfmt_misc with the F flag before verifying the ARM64 rootfs.' >&2
    exit 2
fi

output=$(realpath -e -- "$1")
destination=$(realpath -e -- "$2")
archive=$output/artifacts/rootfs.tar.xz
kernel=$output/work/kernel-build/arch/arm64/boot/Image
test -f "$archive"
test -f "$kernel"
if [[ -f $output/artifacts/SOURCES.txt ]] &&
   grep -q '^phosh-torch-name-patch-sha256=' "$output/artifacts/SOURCES.txt"; then
    project_scripts=$(cd -- "$(dirname -- "$0")" && pwd)
    python3 "$project_scripts/verify-phosh-torch.py" "$output" | tee "$destination/torch-boot-dtb.txt"
fi
scratch=$(mktemp -d)
guest=
stop_guest() {
    if [[ -n $guest ]]; then
        kill -TERM "$guest" 2>/dev/null || true
        wait "$guest" || true
        guest=
    fi
}
publish_logs() {
    stop_guest
    local serial_log
    for serial_log in "$scratch"/qemu-*.txt; do
        if [[ -f $serial_log ]]; then
            cp -- "$serial_log" "$destination/"
        fi
    done
    rm -rf -- "$scratch"
}
trap publish_logs EXIT
root=$scratch/root
disk=$scratch/test-usb.img

mkdir "$root"
tar --xattrs --xattrs-include='*' --acls --numeric-owner -xpf "$archive" -C "$root"
if [[ ! -s $root/etc/pam.d/login ]]; then
    echo 'Missing the Ubuntu login PAM policy required for Phrog.' >&2
    exit 1
fi
chroot "$root" dpkg --print-architecture | tee "$destination/arm64-smoke.txt"
chroot "$root" /usr/libexec/phosh --version | tee -a "$destination/arm64-smoke.txt"
chroot "$root" phoc --version | tee -a "$destination/arm64-smoke.txt"
chroot "$root" dpkg-query -W phrog | tee -a "$destination/arm64-smoke.txt"
if [[ -f $root/usr/lib/udev/rules.d/80-salami-charge-limit.rules ]]; then
    # udevadm requires /proc when opening the rules file. The unpacked root has none.
    udevadm verify "$root/usr/lib/udev/rules.d/80-salami-charge-limit.rules"
    systemctl --root="$root" is-enabled upower.service | tee -a "$destination/arm64-smoke.txt"
    grep -qx '[01]' "$root/var/lib/upower/charging-threshold-status"
    test "$(stat -c %s "$root/var/lib/upower/charging-threshold-status")" = 1
fi
if [[ -f $output/artifacts/salami-charge-limit_arm64.deb ]]; then
    chroot "$root" dpkg-query -W salami-charge-limit | tee -a "$destination/arm64-smoke.txt"
    systemctl --root="$root" is-enabled salami-charge-limit.service | tee -a "$destination/arm64-smoke.txt"
    chroot "$root" env GSETTINGS_BACKEND=memory XDG_CURRENT_DESKTOP=Phosh:GNOME \
        gsettings get sm.puri.phosh.plugins quick-settings | grep -F "'salami-charge-limit'"
    grep -Fxq 'libphosh-plugin-salami-charge-limit.so: phosh-quick-setting-widget' \
        "$root/usr/lib/aarch64-linux-gnu/phosh/plugins/giomodule.cache"
    (cd "$root"; md5sum --strict --quiet -c var/lib/dpkg/info/salami-charge-limit.md5sums)
fi
if [[ -f $root/usr/lib/salami/check-ims ]]; then
    chroot "$root" dpkg-query -W modemmanager 81voltd gnome-calls callaudiod chatty \
        | tee -a "$destination/arm64-smoke.txt"
    chroot "$root" /usr/lib/salami/check-ims --help >/dev/null
    test -L "$root/etc/systemd/system/ModemManager.service.wants/81voltd.service"
    test ! -e "$root/var/lib/rmtfs/.salami-mobile-ready"
fi
systemctl --root="$root" is-enabled greetd.service | tee -a "$destination/arm64-smoke.txt"
systemctl --root="$root" get-default | tee -a "$destination/arm64-smoke.txt"
release=$(<"$output/work/kernel-build/include/config/kernel.release")
package=linux-image-$release
version=$(dpkg-deb -f "$output/artifacts/$package.deb" Version)
installed=$(chroot "$root" dpkg-query -W -f '${Version}' "$package")
test "$installed" = "$version"
printf '%s\t%s\n' "$package" "$installed" | tee "$destination/kernel-package.txt"
test -s "$root/usr/lib/modules/$release/modules.dep"
cmp "$root/boot/boot.img-$release" "$output/artifacts/boot-phosh-usb.img"
if [[ $release == *-server ]]; then
    list=$output/artifacts/server-packages.tsv
    test -s "$list"
    mapfile -t server_packages < <(cut -f1 "$list")
    chroot "$root" dpkg-query -W -f '${db:Status-Status}\t${Package}\t${Version}\n' "${server_packages[@]}" |
        awk -F '\t' '$1 != "installed" {exit 1} {print $2 "\t" $3}' | cmp - "$list"
    if [[ -x $root/usr/local/sbin/salami-svc ]]; then
        for unit in docker.service containerd.service smbd.service avahi-daemon.service \
            salami-wsdd.service salami-net-guard.service salami-node-identity.service; do
            systemctl --root="$root" is-enabled --quiet "$unit"
        done
        for unit in cockpit.socket nmbd.service nfs-server.service salami-webdav.service salami-vnc.service; do
            if systemctl --root="$root" is-enabled --quiet "$unit"; then
                echo "Unexpected auto-start of $unit" >&2
                exit 1
            fi
        done
    else
        for unit in docker.service containerd.service cockpit.socket; do
            systemctl --root="$root" is-enabled --quiet "$unit"
        done
        for unit in smbd.service nmbd.service; do
            if systemctl --root="$root" is-enabled --quiet "$unit"; then
                echo "Unexpected auto-start of $unit" >&2
                exit 1
            fi
        done
    fi
    echo 'ARM64 server packages and service defaults verified' | tee -a "$destination/arm64-smoke.txt"
fi
if [[ -f $output/artifacts/ADSP-SHA256SUMS ]]; then
    (
        cd "$root/usr/lib/firmware/qcom/sm8550/oneplus/salami"
        sed 's|  adsp/|  |' "$output/artifacts/ADSP-SHA256SUMS" | sha256sum --check --strict --quiet
    )
    printf 'ADSP firmware matches the build manifest\n' | tee -a "$destination/arm64-smoke.txt"
fi
if [[ ${release%-server} == *-voice ]]; then
    (
        cd "$root/usr/lib/firmware/qcom/sm8550"
        sha256sum --check --strict --quiet "$output/artifacts/VOICE-FIRMWARE-SHA256SUMS"
    )
    for module in snd-q6apm q6apm-dai q6apm-lpass-dais q6usb; do
        grep -Eq "/${module}\\.ko(\\.[a-z0-9]+)?:" "$root/usr/lib/modules/$release/modules.dep"
    done
    chroot "$root" /usr/lib/salami/voice-audio --help >/dev/null
    helper_sha=$(sed -n 's/^voice-audio-helper-sha256=//p' "$output/artifacts/SOURCES.txt")
    if [[ -n $helper_sha ]]; then
        printf '%s  %s\n' "$helper_sha" "$root/usr/lib/salami/voice-audio" | sha256sum --check --strict
    fi
    printf 'Salami voice modules, firmware and audio trial entry verified\n' | tee -a "$destination/arm64-smoke.txt"
fi

# Only inject the test into the disposable disk. Older archives lack AppArmor.
check_apparmor=0
if grep -Fxq CONFIG_SECURITY_APPARMOR=y "$output/artifacts/kernel.config" ||
   grep -qs '^phosh-apparmor.config-sha256=' "$output/artifacts/SOURCES.txt"; then
    check_apparmor=1
    systemctl --root="$root" is-enabled apparmor.service
    test -x "$root/usr/lib/salami/verify-apparmor"
    (cd "$root" && sha256sum --strict --quiet -c "$output/artifacts/apparmor-files.sha256")
    chroot "$root" dpkg-query -W -f '${Package}\t${Version}\t${Architecture}\n' apparmor libapparmor1 |
        cmp - "$output/artifacts/apparmor-packages.tsv"
    cat > "$root/etc/systemd/system/salami-check-apparmor.service" <<'EOF'
[Unit]
Requires=apparmor.service
After=apparmor.service
[Service]
Type=oneshot
ExecStartPre=/usr/bin/systemctl is-active apparmor.service
ExecStartPre=/usr/bin/grep -q . /sys/kernel/security/apparmor/profiles
ExecStart=/usr/lib/salami/verify-apparmor
StandardOutput=journal+console
[Install]
WantedBy=multi-user.target
EOF
    systemctl --root="$root" enable salami-check-apparmor.service
fi

# This disk exists only inside the emulator. Use the same name that /init looks for.
truncate -s 8G "$disk"
sfdisk --no-reread --no-tell-kernel "$disk" <<'EOF'
label: gpt
unit: sectors

start=2048, size=16773120, type=linux, name="salami_phosh_usb"
EOF
mke2fs -q -t ext4 -F -b 4096 -d "$root" -E offset=1048576 "$disk" 2096640

start_guest() {
    local serial_log=$1
    shift
    timeout --kill-after=5s 360s qemu-system-aarch64 \
        -machine virt -cpu cortex-a72 -m 2048 -smp 2 \
        -kernel "$kernel" -nographic -serial stdio -monitor none -nic none -no-reboot \
        "$@" > "$serial_log" 2>&1 &
    guest=$!
}

wait_for_log() {
    local serial_log=$1 pattern=$2
    until grep -Eq "$pattern" "$serial_log"; do
        if ! kill -0 "$guest" 2>/dev/null; then
            tail -60 "$serial_log" >&2
            return 1
        fi
        sleep 2
    done
    grep -E "$pattern" "$serial_log"
}

make_rejection_disk() {
    local image=$1 tree=$2
    truncate -s 64M "$image"
    sfdisk --no-reread --no-tell-kernel "$image" <<'EOF'
label: gpt
unit: sectors

start=2048, size=126976, type=linux, name="salami_phosh_usb"
EOF
    mke2fs -q -t ext4 -F -b 4096 -d "$tree" -E offset=1048576 "$image" 15872
}

reject=$scratch/reject
mkdir -p "$reject/etc" "$reject/sbin"
printf '#!/bin/sh\nexit 1\n' > "$reject/sbin/init"
chmod 755 "$reject/sbin/init"
make_rejection_disk "$scratch/usb-marker.img" "$reject"
printf 'Salami QEMU fixture\n' > "$reject/etc/salami-phosh-release"
make_rejection_disk "$scratch/non-usb.img" "$reject"
mv "$reject/sbin/init" "$scratch/control-init"
mkdir -m 755 "$reject/sbin/init"
make_rejection_disk "$scratch/usb-init-dir.img" "$reject"

log=$scratch/qemu-reject-non-usb.txt
internal_checksum=$(sha256sum -- "$scratch/non-usb.img")
start_guest "$log" -drive if=none,id=nonusb,format=raw,file="$scratch/non-usb.img" \
    -device virtio-blk-device,drive=nonusb
wait_for_log "$log" 'vda: vda1'
wait_for_log "$log" 'salami: root salami_phosh_usb not usable \(not found\)'
stop_guest
printf '%s\n' "$internal_checksum" | sha256sum --check --strict

for reason in marker init-dir; do
    image=$scratch/usb-$reason.img
    log=$scratch/qemu-reject-usb-$reason.txt
    checksum=$(sha256sum -- "$image")
    start_guest "$log" -device qemu-xhci,id=xhci \
        -drive if=none,id=rootusb,format=raw,file="$image" \
        -device usb-storage,bus=xhci.0,drive=rootusb
    wait_for_log "$log" 'salami: root salami_phosh_usb not usable \(/dev/sd[a-z]+[0-9]+\)'
    stop_guest
    printf '%s\n' "$checksum" | sha256sum --check --strict
done
for log in "$scratch"/qemu-reject-*.txt; do
    if grep -Eq 'salami: switching to|Kernel panic|Oops:' "$log"; then
        echo "QEMU failed to reject an invalid root safely: $log" >&2
        exit 1
    fi
done

log=$scratch/qemu-systemd.txt
start_guest "$log" -device qemu-xhci,id=xhci \
    -drive if=none,id=nonusb,format=raw,file="$scratch/non-usb.img" \
    -device virtio-blk-device,drive=nonusb \
    -drive if=none,id=rootusb,format=raw,file="$disk" \
    -device usb-storage,bus=xhci.0,drive=rootusb
wait_for_log "$log" 'salami: non-USB disk /dev/vda is read-only'
wait_for_log "$log" 'salami: switching to /dev/sd[a-z]+[0-9]+ \(salami_phosh_usb\)'
# The network suite assigns node-xxxx before the first serial login.
login_host=salami-phosh
if [[ -x $root/usr/local/lib/salami-net-suite/salami-node-identity.sh ]]; then
    login_host='(salami-phosh|node-[0-9a-f]{4})'
fi
wait_for_log "$log" "Reached target .*Graphical Interface|^${login_host} login:"
if (( check_apparmor )); then
    wait_for_log "$log" 'Salami AppArmor enforcement passed'
fi
stop_guest
printf '%s\n' "$internal_checksum" | sha256sum --check --strict
