#!/usr/bin/env bash
# Package the matching RPMh candidate modules over the installed root in RAM.
set -euo pipefail
umask 077
if [[ ${1:-} != --private-mounts ]]; then
    exec unshare --mount --propagation private bash "$0" --private-mounts "$@"
fi
shift
if [[ $# -lt 3 || $# -gt 4 || $EUID != 0 ]]; then
    echo 'Usage (as root): build-rpmh-ram-trial.sh PHOSH_BUILD STOCK_GPT_BACKUP|--server-probe NEW_OUTPUT [GNOME_SESSION_ARTIFACTS]' >&2
    exit 2
fi

project=$(cd -- "$(dirname -- "$0")/.." && pwd)
trial_modem=${SALAMI_TRIAL_MODEM:-on}
case $trial_modem in
    on|off) ;;
    *) echo 'Set SALAMI_TRIAL_MODEM to on or off.' >&2; exit 2 ;;
esac
trial_reset=${SALAMI_TRIAL_RESET:-off}
case $trial_reset in
    off|8min) ;;
    *) echo 'Set SALAMI_TRIAL_RESET to off or 8min.' >&2; exit 2 ;;
esac
base=$(realpath -e -- "$1")
probe=0
if [[ $2 == --server-probe ]]; then
    probe=1
else
    stock=$(realpath -e -- "$2")
fi
out=$(realpath -m -- "$3")
[[ ! -e $out && $out != *[!a-zA-Z0-9_./+-]* ]]
work=$base/work
obj=$work/kernel-build
src=$work/kernel
base_cpio=$work/initramfs/firstboot.cpio
release=$(<"$obj/include/config/kernel.release")
server=0
case $release in
    7.3.5-salami-phosh-adsp-rpmh-trial) ;;
    7.3.5-salami-phosh-adsp-rpmh-trial-server)
        [[ $trial_reset == 8min && $trial_modem == off && $# == 3 ]] || {
            echo 'Server RAM tests require SALAMI_TRIAL_RESET=8min, SALAMI_TRIAL_MODEM=off and no GNOME overlay.' >&2
            exit 2
        }
        server=1 ;;
    *) exit 2 ;;
esac
[[ $probe == 0 || $server == 1 ]]
grep -Fxq 'CONFIG_INITRAMFS_FORCE=y' "$obj/.config"
kernel_package=$work/kernel-package/linux-image-$release.deb
(cd "$work/kernel-package" && sha256sum --check --strict --quiet SHA256SUMS)

worker_dir=
worker_name=gnome-session-init-worker
if [[ $# == 4 ]]; then
    worker_dir=$(realpath -e -- "$4")
    worker_manifest=$(<"$worker_dir/SHA256SUMS")
    [[ $worker_manifest =~ ^[0-9a-f]{64}"  $worker_name"$ ]]
    (cd "$worker_dir" && sha256sum --check --strict --quiet SHA256SUMS)
    LC_ALL=C aarch64-linux-gnu-readelf -h "$worker_dir/$worker_name" | grep -qE 'Machine:[[:space:]]+AArch64$'
fi

mkdir -m 700 -- "$out"
scratch=$(mktemp -d "$(dirname -- "$base")/rpmh-ram-pack.XXXXXXXX")
cleanup() {
    if mountpoint -q "$base_cpio"; then umount "$base_cpio" || return; fi
    if mountpoint -q "$obj"; then umount "$obj" || return; fi
    if mountpoint -q "$scratch/lower"; then umount "$scratch/lower" || return; fi
    rm -rf -- "$scratch"
}
trap cleanup EXIT
bounded_patches=()
bounded_claim=$project/patches/salami-rpmh-bounded-claim.patch
if git -C "$src" apply --reverse --check "$bounded_claim" 2>/dev/null; then
    lifetime=$project/patches/salami-rpmh-request-lifetime.patch
    git -C "$src" apply --reverse --check "$lifetime"
    # The follow-on changes the wait added by the original RPMh patch.
    # Verify the original against a copy with the follow-on reverted.
    proof=$scratch/rpmh-source
    mkdir -p "$proof/drivers/soc/qcom"
    cp "$src/drivers/soc/qcom/"{rpmh-rsc.c,rpmh-internal.h} "$proof/drivers/soc/qcom/"
    git -C "$proof" apply --reverse "$bounded_claim"
    git -C "$proof" apply --reverse --check "$project/patches/salami-rpmh-tcs.patch"
    bounded_patches=("$lifetime" "$bounded_claim")
else
    git -C "$src" apply --reverse --check "$project/patches/salami-rpmh-tcs.patch"
fi
mkdir "$scratch/"{lower,upper,work}
if [[ $probe == 1 ]]; then
    python3 -B "$project/scripts/probes/server/stage-probe.py" "$base" "$scratch" "$out"
else
payload=$scratch/payload
# The parent scratch directory protects these files on the build host.
# The archive becomes the runtime overlay and its directories must be traversable.
install -d -m 0755 "$payload" "$payload/usr" "$payload/usr/lib" "$payload/usr/lib/modules" \
    "$payload/etc" "$payload/etc/systemd" "$payload/etc/systemd/system" \
    "$payload/etc/systemd/system/timers.target.wants" "$payload/etc/udev" "$payload/etc/udev/rules.d"

if [[ -n $worker_dir ]]; then
    worker_path=usr/libexec/$worker_name
    # The confirmed 50.1-0ubuntu0.1 program in the installed PHB110 root.
    stock_worker_sha=2a54e8b1d8bd6d90c175a88aebc2fc7a2b6cc807db293b5edc5f028062bce5a9
    install -d -m 0755 "$payload/usr/libexec"
    install -m 0755 "$worker_dir/$worker_name" "$payload/$worker_path"
    printf '%s  %s\n' "$stock_worker_sha" "$worker_path" > "$out/gnome-session-base-worker.sha256"
    printf '%s  %s\n' "${worker_manifest%% *}" "$worker_path" > "$out/gnome-session-trial-worker.sha256"
    (cd "$payload" && sha256sum --check --strict --quiet "$out/gnome-session-trial-worker.sha256")
fi

if grep -Fxq 'CONFIG_PSTORE_CONSOLE=y' "$obj/.config" &&
    grep -Fxq 'CONFIG_DETECT_HUNG_TASK=y' "$obj/.config"; then
    # Keep PID 1's shutdown milestones in the same ring as the blocked stacks.
    manager_config=$payload/etc/systemd/system.conf.d
    sysctl_config=$payload/etc/sysctl.d
    install -d -m 0755 "$manager_config" "$sysctl_config"
    printf '[Manager]\nLogTarget=kmsg\n' > "$manager_config/70-salami-rpmh-console.conf"
    # Ubuntu applies console level 4 after boot, which filters INFO from pstore.
    install -m 0644 "$project/config/salami-rpmh-console.conf" "$sysctl_config/99-salami-rpmh-console.conf"
    chmod 0644 "$manager_config/70-salami-rpmh-console.conf"
fi

build_id="rpmh-ram-$(date -u +%Y%m%dT%H%M%SZ)"
if [[ $server == 1 ]]; then build_id=server-$build_id; fi
printf '%s\n' "$build_id" > "$out/build-id.txt"
printf '%s\n' "$trial_modem" > "$out/trial-modem.txt"
printf '%s\n' "$trial_reset" > "$out/trial-reset.txt"
printf '%s\n' phb110-ubuntu-userdata-20261205T050700Z > "$scratch/base-build"
if [[ -d $stock ]]; then
    python3 "$project/scripts/make-ufs-trial-layout.py" "$stock" > "$out/ufs-layout"
elif [[ -f $stock ]]; then
    python3 "$project/scripts/make-ufs-trial-layout.py" --normalize "$stock" > "$out/ufs-layout"
else
    echo "Expected stock GPT backup directory or ufs-layout file: $stock" >&2
    exit 2
fi
[[ $(wc -l <"$out/ufs-layout") == 6 ]]
dpkg-deb -x "$kernel_package" "$scratch/deb"
(umask 022; depmod -b "$scratch/deb" "$release")
mv "$scratch/deb/lib/modules/$release" "$payload/usr/lib/modules/"
modules=$payload/usr/lib/modules/$release
test -s "$modules/modules.dep"
for path in fs/overlayfs/overlay drivers/phy/qualcomm/phy-qcom-qmp-ufs; do
    module=$modules/kernel/$path.ko
    [[ $(modinfo -F vermagic "$module") == "$release "* && -z $(modinfo -F depends "$module") ]]
done
units=$payload/etc/systemd/system
if [[ $trial_modem == off ]]; then
    # On PHB110 rmtfs starts the modem remote processor. Mask it in the RAM
    # overlay for a cold-boot comparison with the same firmware and modules.
    ln -s /dev/null "$units/rmtfs.service"
fi
cat > "$units/salami-rpmh-trial-return.service" <<'EOF'
[Unit]
Description=Return from the temporary Salami RPMh trial
ConditionPathExists=/run/salami-userdata-trial/boot-id

[Service]
Type=oneshot
ExecStart=/usr/bin/systemctl --no-block reboot
EOF
cat > "$units/salami-rpmh-trial-return.timer" <<'EOF'
[Unit]
Description=Return to the installed Salami boot
ConditionPathExists=/run/salami-userdata-trial/boot-id

[Timer]
OnBootSec=180s
AccuracySec=1s

[Install]
WantedBy=timers.target
EOF
ln -s ../salami-rpmh-trial-return.timer "$units/timers.target.wants/"
udev_rule=$payload/etc/udev/rules.d/60-salami-ufs-read-only.rules
cat > "$udev_rule" <<'EOF'
ACTION=="add", SUBSYSTEM=="block", KERNELS=="1d84000.ufshc", ATTR{ro}=="0", RUN+="/usr/sbin/blockdev --setro %N"
EOF
chmod 0644 "$units/salami-rpmh-trial-return.service" "$units/salami-rpmh-trial-return.timer" "$udev_rule"
if [[ $server == 1 ]]; then
    bash "$project/scripts/stage-server-ram.sh" "$base" "$payload" "$out"
fi
tar --numeric-owner --owner=0 --group=0 --sort=name -cpf "$scratch/upper.tar" -C "$payload" .
(cd "$scratch" && sha256sum upper.tar) > "$out/upper-manifest.txt"
awk -v init="$project/scripts/initramfs/ufs-trial-init.sh" -v id="$out/build-id.txt" '
    $2=="/init" {$3=init; i++}
    $2=="/etc/build-id" {$3=id; b++}
    $2!="/etc/root-partlabel" {print}
    END {if (i!=1 || b!=1) exit 1}
' "$work/initramfs/rootfs.list" > "$scratch/ramfs.list"
cat >> "$scratch/ramfs.list" <<EOF
file /etc/ufs-layout $out/ufs-layout 0400 0 0
file /etc/userdata-base-build $scratch/base-build 0400 0 0
file /bin/overlay.ko $modules/kernel/fs/overlayfs/overlay.ko 0400 0 0
file /bin/phy-qcom-qmp-ufs.ko $modules/kernel/drivers/phy/qualcomm/phy-qcom-qmp-ufs.ko 0400 0 0
file /bin/userdata-root $project/scripts/initramfs/userdata-overlay-root.sh 0400 0 0
dir /overlay-payload 0700 0 0
file /overlay-payload/upper.tar $scratch/upper.tar 0400 0 0
file /overlay-payload/SHA256SUMS $out/upper-manifest.txt 0400 0 0
EOF
fi
if [[ $trial_reset == 8min ]]; then
    # The early recovery path also returns to the installed slot in this mode.
    reset_dir=$scratch/reset-module
    mkdir "$reset_dir"
    cp "$project/scripts/initramfs/salami-trial-reset.c" "$reset_dir/"
    printf '%s\n' 'obj-m := salami-trial-reset.o' > "$reset_dir/Kbuild"
    make -s -C "$src" O="$obj" M="$reset_dir" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= modules
    reset_module=$reset_dir/salami-trial-reset.ko
    [[ $(modinfo -F vermagic "$reset_module") == "$release "* && -z $(modinfo -F depends "$reset_module") ]]
    printf 'file /bin/salami-trial-reset.ko %s 0400 0 0\n' "$reset_module" >> "$scratch/ramfs.list"
else
    aarch64-linux-gnu-gcc -static -Os -s "$project/scripts/initramfs/reboot-fastboot.c" -o "$scratch/salami-fastboot"
    printf 'file /bin/salami-fastboot %s 0755 0 0\n' "$scratch/salami-fastboot" >> "$scratch/ramfs.list"
fi
if [[ -n $worker_dir ]]; then
    printf 'file /overlay-payload/BASE-WORKER-SHA256 %s 0400 0 0\n' \
        "$out/gnome-session-base-worker.sha256" >> "$scratch/ramfs.list"
fi
sh -n "$project/scripts/initramfs/userdata-overlay-root.sh"
"$work/initramfs/gen_init_cpio" -t 0 "$scratch/ramfs.list" > "$scratch/ram.cpio"
sha256sum "$base_cpio" "$obj/arch/arm64/boot/Image" > "$scratch/base.sha256"
mount --bind "$obj" "$scratch/lower"
mount -o remount,bind,ro "$scratch/lower"
mount -t overlay overlay -o "lowerdir=$scratch/lower,upperdir=$scratch/upper,workdir=$scratch/work" "$obj"
mount --bind "$scratch/ram.cpio" "$base_cpio"
make -s -C "$src" O="$obj" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= -j4 Image
gzip -dc "$obj/usr/initramfs_inc_data" | cmp - "$scratch/ram.cpio"
cmp "$obj/.config" "$scratch/lower/.config"
cmp "$obj/Module.symvers" "$scratch/lower/Module.symvers"
[[ $(<"$obj/include/config/kernel.release") == "$release" ]]

cp "$obj/arch/arm64/boot/Image" "$out/Image-rpmh-ram"
dtb=$obj/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb
cp "$dtb" "$out/salami.dtb"
cat "$out/Image-rpmh-ram" "$out/salami.dtb" > "$obj/Image-dtb"
export MKBOOTIMG=$work/mkbootimg/mkbootimg.py AVBTOOL=$work/avb/avbtool.py CROSS_COMPILE=aarch64-linux-gnu-
SALAMI_BOOT_ONLY=1 sh "$work/reference/tools/package-kernel.sh" \
    "$src" "$obj" "$scratch/package" rpmh-ram
install -m 600 "$scratch/package/boot.img" "$out/boot-rpmh-ram.img"
cp "$scratch/package/evidence/avb.txt" "$out/avb.txt"
cp "$obj/.config" "$out/kernel.config"
umount "$base_cpio"
umount "$obj"
sha256sum --check --strict --quiet "$scratch/base.sha256"
sha256sum "$kernel_package" "$project/patches/salami-rpmh-tcs.patch" "${bounded_patches[@]}" "$0" > "$out/SOURCES.txt"
if [[ $probe == 0 ]]; then
    sha256sum "$project/scripts/initramfs/"{ufs-trial-init.sh,userdata-overlay-root.sh,reboot-fastboot.c} >> "$out/SOURCES.txt"
fi
if [[ $trial_reset == 8min ]]; then
    sha256sum "$project/scripts/initramfs/salami-trial-reset.c" >> "$out/SOURCES.txt"
fi
if [[ $probe == 1 ]]; then
    sha256sum "$project/scripts/probes/server/"{stage-probe.py,probe-init.sh,probe-tests.sh,probe-io.c,kernel-checks.sh} \
        "$base/artifacts/SHA256SUMS" "$project/config/phosh-server/smb.conf" >> "$out/SOURCES.txt"
elif [[ $server == 1 ]]; then
    sha256sum "$project/scripts/stage-server-ram.sh" "$base/artifacts/SHA256SUMS" \
        "$project"/config/phosh-server/*.conf "$project/config/phosh-server/samba-ram.files" >> "$out/SOURCES.txt"
fi
for patch in "$project/patches/"{salami-rpmh-irq-drain,salami-ipa-gsi-irq-lock,sm8550-mdss-smmu-handoff,salami-mm0-keepalive,salami-mdss-runtime-hold,salami-mdss-icc-errors,salami-mdss-probe-resume}.patch; do
    if git -C "$src" apply --reverse --check "$patch" 2>/dev/null; then
        sha256sum "$patch" >> "$out/SOURCES.txt"
    fi
done
panel_readback=$project/patches/salami-panel-power-readback.patch
panel_id=$project/patches/salami-panel-model-id.patch
if git -C "$src" apply --reverse --check "$panel_id" 2>/dev/null; then
    # Both patches add attributes to the same group. Verify them in reverse order.
    panel_source=drivers/gpu/drm/panel/panel-samsung-amb670yf07.c
    panel_proof=$scratch/panel-source
    install -D -m 0644 "$src/$panel_source" "$panel_proof/$panel_source"
    git -C "$panel_proof" apply --reverse "$panel_id"
    git -C "$panel_proof" apply --reverse --check "$panel_readback"
    sha256sum "$panel_readback" "$panel_id" >> "$out/SOURCES.txt"
elif git -C "$src" apply --reverse --check "$panel_readback" 2>/dev/null; then
    sha256sum "$panel_readback" >> "$out/SOURCES.txt"
fi
panel_fhd=$project/patches/salami-panel-fhd-trial.patch
if git -C "$src" apply --reverse --check "$panel_fhd" 2>/dev/null; then
    sha256sum "$panel_fhd" >> "$out/SOURCES.txt"
fi
if [[ -n $worker_dir ]]; then
    sha256sum "$worker_dir/$worker_name" "$project/patches/gnome-session-subscribe-shutdown.patch" >> "$out/SOURCES.txt"
fi
(cd "$out" && sha256sum -- * > "$scratch/checks" && mv "$scratch/checks" SHA256SUMS &&
    sha256sum --check --strict --quiet SHA256SUMS)
printf 'Built verified RAM boot image: %s/boot-rpmh-ram.img\n' "$out"
