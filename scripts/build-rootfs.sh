#!/usr/bin/env bash
set -euo pipefail

bootstrap_only=0
if [[ ${1:-} == --bootstrap ]]; then
    bootstrap_only=1
    shift
fi
work=${1:?build directory}
project=$(cd -- "$(dirname -- "$0")/.." && pwd)
root=$work/rootfs
base=$work/ubuntu-base
mirror=https://ports.ubuntu.com/ubuntu-ports
lists=("$project/config/phosh-packages.txt")
if [[ ${SALAMI_SERVER:-0} == 1 ]]; then
    lists+=("$project/config/phosh-server-packages.txt")
    if [[ ${SALAMI_NET_SUITE:-1} == 1 ]]; then
        lists+=("$project/config/phosh-net-suite-packages.txt")
    fi
fi
packages=$(awk '!/^#/ && NF && !seen[$1]++ {print $1}' "${lists[@]}" | paste -sd, -)
preview_version=0.54.0-1+salami.preview1

# Package download and extraction can run while the kernel builds. Publish the
# base directory only once mmdebstrap succeeds.
(
    flock -x 9
    if [[ ! -d $base ]]; then
        staging=$(mktemp -d "$work/ubuntu-base.XXXXXX")
        chmod 755 "$staging"
        mmdebstrap --mode=root --architectures=arm64 --variant=apt \
            --components=main,restricted,universe \
            --aptopt='APT::Install-Recommends "false"' --aptopt='Acquire::Retries "3"' \
            --include="$packages" resolute "$staging" \
            "deb $mirror resolute main restricted universe" \
            "deb $mirror resolute-updates main restricted universe" \
            "deb $mirror resolute-security main restricted universe"
        mv -T "$staging" "$base"
    fi
) 9>"$work/.ubuntu-base.lock"
if [[ $bootstrap_only == 1 ]]; then
    exit 0
fi

preview_dir=${SALAMI_PHOSH_PREVIEW_DIR:-}
if [[ -n $preview_dir ]]; then
    preview_dir=$(realpath -e -- "$preview_dir")
    for file in \
        "phosh_${preview_version}_arm64.deb" \
        "phosh-common_${preview_version}_all.deb" \
        "phoc_${preview_version}_arm64.deb"; do
        test -f "$preview_dir/$file" && test ! -L "$preview_dir/$file" || {
            echo "Missing preview package: $preview_dir/$file" >&2
            exit 1
        }
    done
    test -s "$preview_dir/SHA256SUMS"
else
    preview_dir="$work/phosh-preview-packages"
    preview_build="$work/phosh-preview-build"
    test ! -e "$preview_dir"
    test ! -e "$preview_build"
    cp -a --reflink=auto -- "$base" "$preview_build"
    bash "$project/scripts/build-phosh-preview-packages.sh" "$preview_build" "$preview_dir"
    rm -rf -- "$preview_build"
fi

kernel_deb=${2:?kernel package}
release=${3:?kernel release}
mv -T "$base" "$root"
chmod 755 "$root"
SALAMI_BUILD_WORK=$work SALAMI_BUILD_KERNEL=$kernel_deb \
    bash "$project/scripts/customize-phosh.sh" "$root"
# Ship the server without listening for NFS or RPC until the owner opts in.
systemctl --root="$root" disable nfs-server.service rpcbind.service rpcbind.socket
test -x "$root/usr/sbin/exportfs"
test -x "$root/usr/sbin/rpc.nfsd"
modprobe -d "$root" -S "$release" --show-depends nfsd >/dev/null
if [[ ${SALAMI_SERVER:-0} == 1 ]]; then
    bash "$project/scripts/stage-phosh-server.sh" "$work"
    if [[ ${SALAMI_NET_SUITE:-1} == 1 ]]; then
        bash "$project/scripts/stage-salami-net-suite.sh" "$root"
    fi
fi

# Only apply the local reconnect backport on the matching Ubuntu base.
if [[ -n ${SALAMI_MM_RECONNECT_DIR:-} ]]; then
    bash "$project/scripts/stage-mm-reconnect.sh" "$root" "$SALAMI_MM_RECONNECT_DIR" \
        "$work/delivery/modemmanager-reconnect.sha256"
fi

bash "$project/scripts/stage-phosh-preview.sh" "$root" "$preview_dir" \
    "$work/delivery/phosh-preview.sha256"
install -m 644 -- \
    "$preview_dir/phosh_${preview_version}_arm64.deb" \
    "$preview_dir/phosh-common_${preview_version}_all.deb" \
    "$preview_dir/phoc_${preview_version}_arm64.deb" \
    "$work/delivery/"

chroot "$root" dpkg --audit > "$work/dpkg-audit.txt"
if [[ -s $work/dpkg-audit.txt ]]; then
    cat "$work/dpkg-audit.txt" >&2
    exit 1
fi
chroot "$root" apt-get check
bash "$project/scripts/stage-phosh-apparmor.sh" "$work"
chroot "$root" dpkg-query -W -f '${Package}\t${Version}\t${Architecture}\n' > "$work/delivery/packages.tsv"
grep -Fxq 'VERSION_CODENAME=resolute' "$root/etc/os-release"
[[ $(chroot "$root" dpkg --print-architecture) == arm64 ]]
[[ $(chroot "$root" dpkg-query -W -f '${Version}' phosh) == "$preview_version" ]]
[[ $(chroot "$root" dpkg-query -W -f '${Version}' phosh-common) == "$preview_version" ]]
[[ $(chroot "$root" dpkg-query -W -f '${Version}' phoc) == "$preview_version" ]]
grep -aFq 'Using renderer DRM node for offscreen thumbnails' "$root/usr/bin/phoc"
test -s "$work/delivery/phosh-preview.sha256"
test -s "$root/usr/share/wayland-sessions/phosh.desktop"
test -x "$root/usr/bin/phrog"
test -x "$root/usr/bin/gnome-calls"
test -x "$root/usr/bin/chatty"
test -x "$root/usr/bin/81voltd"
test -x "$root/usr/lib/salami/check-ims"
test -x "$root/usr/libexec/upowerd"
cmp "$project/config/80-salami-charge-limit.rules" "$root/usr/lib/udev/rules.d/80-salami-charge-limit.rules"
test -L "$root/etc/systemd/system/graphical.target.wants/upower.service"
test -L "$root/etc/systemd/system/graphical.target.wants/salami-charge-limit.service"
cmp "$project/config/salami-charge-limit.service" "$root/usr/lib/systemd/system/salami-charge-limit.service"
cmp "$project/scripts/salami-charge-boot.sh" "$root/usr/lib/salami/check-charge-limit"
grep -qx '[01]' "$root/var/lib/upower/charging-threshold-status"
test "$(stat -c %s "$root/var/lib/upower/charging-threshold-status")" = 1
test -s "$root/usr/share/libcamera/ipa/simple/uncalibrated.yaml"
test -s "$root/usr/lib/aarch64-linux-gnu/spa-0.2/libcamera/libspa-libcamera.so"
test -L "$root/etc/systemd/system/ModemManager.service.wants/81voltd.service"
cmp "$project/config/salami-ims-boot.conf" "$root/etc/systemd/system/81voltd.service.d/70-salami-ims-boot.conf"
cmp "$project/config/salami-ims-boot.service" "$root/etc/systemd/system/salami-ims-boot.service"
cmp "$project/scripts/salami-ims-boot.py" "$root/usr/lib/salami/ims-boot/recover.py"
cmp "$project/scripts/check-salami-ims.py" "$root/usr/lib/salami/ims-boot/check-ims"
test ! -L "$root/etc/systemd/system/default.target.wants/81voltd.service"
# Ubuntu's greetd and greetd-greeter PAM stacks both include the login policy.
test -s "$root/etc/pam.d/login"
test -x "$root/usr/sbin/sshd"
if [[ -n ${SALAMI_SSH_AUTHORIZED_KEYS_FILE:-} ]]; then
    systemctl --root="$root" is-enabled --quiet ssh.service
    cmp "$SALAMI_SSH_AUTHORIZED_KEYS_FILE" "$root/home/salami/.ssh/authorized_keys"
fi
test -s "$root/usr/lib/modules/$release/modules.dep"
grep -q '/snd-soc-tfa987x\.ko' "$root/usr/lib/modules/$release/modules.dep"
grep -Eq '/system_heap\.ko([.:]|$)' "$root/usr/lib/modules/$release/"{modules.dep,modules.builtin}
cmp "$root/boot/boot.img-$release" "$work/kernel-package/boot.img"
test -e "$root/etc/systemd/system/graphical.target.wants/greetd.service" || \
    systemctl --root="$root" is-enabled greetd.service

while IFS=$'\t' read -r package _; do
    case "$package" in
        ubuntu-desktop|ubuntu-desktop-minimal|ubuntu-session|gnome-shell|gdm3|gdm)
            echo "Unexpected GNOME desktop package in Phosh profile: $package" >&2
            exit 1
            ;;
    esac
done < "$work/delivery/packages.tsv"

ln -sfn ../run/systemd/resolve/stub-resolv.conf "$root/etc/resolv.conf"
tar --xattrs --xattrs-include='*' --acls --numeric-owner --sort=name \
    -I 'xz -T0 -3' -cpf "$work/delivery/rootfs.tar.xz" -C "$root" .
xz -t "$work/delivery/rootfs.tar.xz"
