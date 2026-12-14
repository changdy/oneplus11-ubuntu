set -euo pipefail
if [ "${1:-}" != --private ]; then
    exec unshare --mount --propagation private bash "$0" --private "$@"
fi
shift

artifacts=$(cd -- "$(dirname -- "$0")/.." && pwd)
here="$artifacts/hardware-peripherals-20261205/torch-trial"
scenario=${1:-torch}
guest_timeout=300s
use_pmic=0
case "$scenario" in
    torch) log=$here/qemu-torch-ui.log ;;
    torch-pmic|torch-pmic-staged|ssc-pmic-staged)
        use_pmic=1
        read -r phosh < "$here/phosh-pmic-output.txt"
        phosh=$(realpath -e "$phosh")
        [[ $phosh == /opt/salami-build/phosh-torch-pmic-* ]]
        log=$here/${phosh##*/}/qemu-$scenario-ui.log
        if [[ $scenario == ssc-pmic-staged ]]; then
            ssc=$(realpath "$here/../ssc-desktop-trial")
            guest_timeout=430s
        fi
        ;;
    ssc)
        ssc=$(realpath "$here/../ssc-desktop-trial")
        log=$ssc/qemu-phosh-sensors.log
        ;;
    camera)
        camera=$(realpath "$here/../camera-trial")
        log=$camera/qemu-phosh-snapshot.log
        guest_timeout=620s
        ;;
    camera-portal)
        camera=$(realpath "$here/../camera-trial")
        log=$camera/qemu-phosh-camera-portal.log
        guest_timeout=520s
        ;;
    haptic)
        haptic=$(realpath "$here/../haptic-trial")
        log=$haptic/qemu-phosh-haptic.log
        ;;
    ist8801|mxm1120|ist8801-profile)
        haptic=$(realpath "$here/../haptic-trial")
        hall=$(realpath "$here/../hall-trial")
        hall_kind=${scenario%-profile}
        log="$artifacts/peripheral-goal-20261210/qemu-${HALL_TEST_LABEL:-hall-service}-$scenario.log"
        ;;
    *) exit 2 ;;
esac
base=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
root_source=/opt/salami-build/phosh-mdss-handoff-20261210T011937Z/work/rootfs
if [[ $use_pmic == 1 ]]; then
    base=$phosh/work
fi
if [[ $scenario == torch-pmic ]]; then
    root_source=$base/rootfs
fi
out=$base/kernel-build
hd=/opt/salami-build/phb110-hall-20261214
r=$artifacts/hall-check-20261214
log=$r/qemu-auto.log
fxt=/opt/salami-build/hall-runtime-qemu.YoJFbVe0
kernel_image=${HALL_TEST_KERNEL_IMAGE:-$out/arch/arm64/boot/Image}
scratch=$(mktemp -d /tmp/salami-torch-ui.XXXXXXXX)
disk=$scratch/usb.img
fixture=$scratch/fixture
root=$fixture/root

cleanup() {
    if mountpoint -q "$root"; then umount "$root"; fi
    if mountpoint -q "$fixture/lower"; then umount "$fixture/lower"; fi
    if mountpoint -q "$fixture"; then umount "$fixture"; fi
    rm -f -- "$disk"
    if [ -d "$fixture" ]; then rmdir "$fixture"; fi
    for subdir in kernel-build kernel; do
        mountpoint -q "$base/$subdir" && umount "$base/$subdir" || :
        mountpoint -q "$scratch/$subdir/lower" && umount "$scratch/$subdir/lower" || :
        test ! -d "$scratch/$subdir" || rm -rf -- "$scratch/$subdir"
    done
    rmdir "$scratch"
}
trap cleanup EXIT
for subdir in kernel kernel-build; do
    mkdir -p "$scratch/$subdir"/{lower,upper,work}
    mount --bind "$base/$subdir" "$scratch/$subdir/lower"
    mount -o remount,bind,ro "$scratch/$subdir/lower"
    mount -t overlay overlay -o "lowerdir=$scratch/$subdir/lower,upperdir=$scratch/$subdir/upper,workdir=$scratch/$subdir/work" "$base/$subdir"
done
mkdir "$fixture"
mount -t tmpfs -o mode=0700,size=512M tmpfs "$fixture"
mkdir "$fixture"/{module,lower,upper,work,root}
mount --bind "$root_source" "$fixture/lower"
mount -o remount,bind,ro "$fixture/lower"
mount -t overlay overlay -o "lowerdir=$fixture/lower,upperdir=$fixture/upper,workdir=$fixture/work" "$root"
if [[ $use_pmic == 1 && $scenario == *-staged ]]; then
    release=$(< "$out/include/config/kernel.release")
    prefix=./lib/modules/$release/kernel/drivers/leds
    flash_modules=("$prefix/led-class-flash.ko" "$prefix/flash/leds-qcom-flash.ko")
    (cd "$base/kernel-package" && sha256sum -c SHA256SUMS)
    dpkg-deb --fsys-tarfile "$base/kernel-package/linux-image-$release.deb" | \
        tar -x -C "$fixture" -- "${flash_modules[@]}"
    for module in "${flash_modules[@]}"; do
        install -D -m 644 "$fixture/$module" "$root/usr/${module#./}"
    done
    depmod -b "$root" "$release"
fi

(cd "$artifacts/peripheral-goal-20261210/hall-ui-tool-packages" && sha256sum -c SHA256SUMS)
for package in "$artifacts/peripheral-goal-20261210/hall-ui-tool-packages/"*.deb; do
    dpkg-deb -x "$package" "$root"
done
cp "$here/fixture.c" "$fixture/module/"
printf 'obj-m := salami_torch_fixture.o\nsalami_torch_fixture-y := fixture.o\n' > "$fixture/module/Makefile"
if [[ $use_pmic == 1 ]]; then
    cp "$here/pmic-fixture.c" "$fixture/module/"
    printf 'obj-m += salami-torch-pmic.o\nsalami-torch-pmic-y := pmic-fixture.o\n' >> "$fixture/module/Makefile"
fi
make -s -C "$base/kernel" O="$out" M="$fixture/module" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= modules
install -D -m 644 "$fixture/module/salami_torch_fixture.ko" "$root/fixture/salami_torch_fixture.ko"
if [[ $use_pmic == 1 ]]; then
    install -m 644 "$fixture/module/salami-torch-pmic.ko" "$root/fixture/"
fi
install -m 755 "$here"/{ui-guest.sh,ui-session.sh,ui-headless.sh} "$root/fixture/"
install -m 644 "$here"/{enumerate.py,phoc-headless.ini,activate-torch.py} "$root/fixture/"
if [ -n "${haptic:-}" ]; then
    mkdir "$fixture/haptic-module"
    cp "$haptic/fixture.c" "$fixture/haptic-module/"
    printf 'obj-m := salami_haptic_fixture.o\nsalami_haptic_fixture-y := fixture.o\n' > "$fixture/haptic-module/Makefile"
    make -s -C "$base/kernel" O="$out" M="$fixture/haptic-module" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
    install -m 644 "$fixture/haptic-module/salami_haptic_fixture.ko" "$root/fixture/"
    install -m 644 "$haptic/verify-phosh-haptic.py" "$root/fixture/"
    install -m 644 "$here/activate-torch.py" "$root/fixture/activate_torch.py"
    install -m 644 "$here/../../../config/70-salami-feedbackd.rules" "$root/usr/lib/udev/rules.d/"
fi
if [ -n "${ssc:-}" ]; then
    desktop_packages=
    if [[ $scenario == ssc-pmic-staged ]]; then
        read -r desktop_packages < "$ssc/desktop-proxy-output-path.txt"
        [[ $desktop_packages == /opt/salami-build/ssc-desktop-proxy-* ]]
    fi
    bash "$ssc/prepare-phosh-sensors.sh" "$base" "$fixture" "$root" "$desktop_packages"
    install -m 644 "$here/activate-torch.py" "$root/fixture/activate_torch.py"
    if [[ $scenario == ssc-pmic-staged ]]; then
        python3 "$ssc/delay-first-discovery.py" "$root/usr/libexec/installed-tests/libssc/ssc-server"
        touch "$root/fixture/ssc-udev-autostart"
    fi
fi
if [ -n "${camera:-}" ]; then
    bash "$camera/prepare-phosh-snapshot.sh" "$base" "$fixture" "$root"
    if [ "$scenario" = camera-portal ]; then
        install -m 644 "$camera/verify-phosh-camera-portal.py" "$root/fixture/"
        ln -s verify-phosh-snapshot.py "$root/fixture/verify_phosh_snapshot.py"
        install -m 644 "$camera/org.example.SalamiCameraProbe.desktop" "$root/usr/share/applications/"
    fi
fi
qemu_dtb=()
if [ -n "${hall:-}" ]; then
    install -m 644 "$fxt"/root/fixture/*.ko "$root/fixture/"
    install -m 644 "$hd/$VER/salami-hall-slider_arm64.deb" "$root/fixture/hall.deb"
    install -m 755 "$hd/guest.sh" "$root/fixture/setup-slider-ui.sh"
    install -m 644 "$hall/verify-slider-ui.py" "$root/fixture/"
    install -m 644 "$root/fixture/verify-phosh-haptic.py" "$root/fixture/verify_phosh_haptic.py"
    echo mxm1120 > "$root/fixture/slider-kind"
    cat > "$root/etc/systemd/user/salami-slider-ui.target" <<'UNIT'
[Unit]
BindsTo=graphical-session.target
After=graphical-session-pre.target
UNIT
    sed -i 's/rmmod ist8801_hall mxm1120_slider salami_hall_fixture/systemctl stop salami-hall-slider.service; rmmod salami_hall_fixture/' "$root/fixture/ui-guest.sh"
    sed -i '/python3 \/fixture\/verify-slider-ui.py/a\    systemctl --user is-active salami-slider-osd.service\n    grep -i "show osd" "$log" || :\n    journalctl --user -u salami-slider-osd.service --no-pager' "$root/fixture/ui-headless.sh"
    sed -i 's/phosh-shell phosh-torch-manager/phosh-shell phosh-torch-manager phosh-shell-dbus-manager phosh-gnome-shell-manager phosh-osd-window/' "$root/fixture/ui-session.sh"
    qemu-system-aarch64 -machine "virt,dumpdtb=$fixture/qemu.dtb" -cpu cortex-a72 -m 1536 -smp 4 -nographic -nic none
    dtc=$base/kernel-build/scripts/dtc/dtc
    "$dtc" -q -I dtb -O dts -o "$fixture/qemu.dts" "$fixture/qemu.dtb"
    sed -i 's/compatible = "linux,dummy-virt"/compatible = "oneplus,salami", "linux,dummy-virt"/; $d' "$fixture/qemu.dts"
    cat "$fxt/hall-fragment.dtsi" >> "$fixture/qemu.dts"
    echo '};' >> "$fixture/qemu.dts"
    "$dtc" -q -I dts -O dtb -o "$fixture/slider-ui.dtb" "$fixture/qemu.dts"
    qemu_dtb=(-dtb "$fixture/slider-ui.dtb")
fi

dpkg-deb -x "$root/fixture/hall.deb" "$root"
printf '%s  /sys/kernel/notes\n' "$(sha256sum "$hd/qemu.notes" | cut -d' ' -f1)" > "$root/usr/lib/salami/hall-slider/kernel.sha256"
systemctl --root "$root" enable salami-hall-slider.service
systemctl --root "$root" is-enabled salami-hall-slider.service
# Mirror the multi-user dependency into the headless test target, before login.
mkdir -p "$root/etc/systemd/system/salami-hall-slider.service.d" "$root/etc/systemd/system/salami-torch-ui.target.wants"
cp -a "$root/etc/systemd/system/multi-user.target.wants/salami-hall-slider.service" "$root/etc/systemd/system/salami-torch-ui.target.wants/"
cat > "$root/etc/systemd/system/salami-hall-slider.service.d/fixture.conf" <<'UNIT'
[Unit]
After=salami-mock-hardware.service
Requires=salami-mock-hardware.service
Before=salami-torch-ui.service
UNIT
cat > "$root/etc/systemd/system/salami-mock-hardware.service" <<'UNIT'
[Unit]
After=systemd-udevd.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/insmod /fixture/hall-runtime-host-fixture.ko
ExecStart=/usr/sbin/insmod /fixture/salami_hall_test_rpmh.ko
ExecStart=/usr/sbin/insmod /fixture/salami_hall_fixture.ko position=0 mxm1120=1
UNIT
sed -i '/^insmod /,/^journalctl /c systemctl is-active salami-hall-slider.service\ntest -c /dev/input/salami-alert-slider\necho PASS_HALL_AUTO_BEFORE_LOGIN' "$root/fixture/setup-slider-ui.sh"
cat > "$root/etc/systemd/system/salami-torch-ui.service" <<'UNIT'
[Unit]
Requires=dbus.service systemd-logind.service systemd-udevd.service
After=dbus.service systemd-logind.service systemd-udevd.service

[Service]
Type=oneshot
ExecStart=/fixture/ui-guest.sh
StandardOutput=journal+console
StandardError=journal+console
UNIT
cat > "$root/etc/systemd/system/salami-torch-ui.target" <<'UNIT'
[Unit]
Requires=salami-torch-ui.service
After=salami-torch-ui.service
UNIT
ln -sfn salami-torch-ui.target "$root/etc/systemd/system/default.target"
ln -sfn /dev/null "$root/etc/systemd/system/systemd-udev-trigger.service"

# Keep the populated USB image file-backed so the host can reclaim its page cache.
truncate -s 8G "$disk"
sfdisk --quiet --no-reread --no-tell-kernel "$disk" <<'GPT'
label: gpt
unit: sectors

start=2048, size=16773120, type=linux, name="salami_phosh_usb"
GPT
mke2fs -q -t ext4 -F -b 4096 -d "$root" -E offset=1048576 "$disk" 2096640

timeout --kill-after=3s "$guest_timeout" qemu-system-aarch64 -machine virt -cpu cortex-a72 -m 1536 -smp 4 \
    -kernel "$kernel_image" "${qemu_dtb[@]}" \
    -device qemu-xhci,id=xhci -drive if=none,id=rootusb,format=raw,file="$disk" \
    -device usb-storage,bus=xhci.0,drive=rootusb \
    -nographic -serial stdio -monitor none -nic none -no-reboot </dev/null > "$log" 2>&1
grep -aE 'Found torch device|Invoking actual Phosh|Phosh LED brightness|Phosh PMIC readback|Phosh haptic|Graphical slider fixture selected|Packaged fbd-alert-slider|Phosh slider position|SSC Phosh|Snapshot fixture|Camera portal fixture|SALAMI_(TORCH|HAPTIC)_PHOSH_UI|SALAMI_PHOSH_(SLIDER|SENSORS|SNAPSHOT|CAMERA_PORTAL)_UI' "$log"
case "$scenario" in
    torch|torch-pmic|torch-pmic-staged) grep -aFq SALAMI_TORCH_PHOSH_UI_PASS "$log" ;;
    haptic) grep -aFq SALAMI_HAPTIC_PHOSH_UI_PASS "$log" ;;
    ssc|ssc-pmic-staged) grep -aFq SALAMI_PHOSH_SENSORS_UI_PASS "$log" ;;
    camera) grep -aFq SALAMI_PHOSH_SNAPSHOT_UI_PASS "$log" ;;
    camera-portal) grep -aFq SALAMI_PHOSH_CAMERA_PORTAL_UI_PASS "$log" ;;
    *) grep -aFq SALAMI_PHOSH_SLIDER_UI_PASS "$log" ;;
esac
if [[ ${HALL_NFC_IMAGE_TEST:-0} == 1 ]]; then
    grep -aF SALAMI_PHOSH_NFC_IMAGE_PASS "$log"
fi
