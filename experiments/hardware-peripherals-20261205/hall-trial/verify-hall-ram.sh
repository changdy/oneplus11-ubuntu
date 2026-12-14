set -euo pipefail
if [ "${1:-}" != --in-private-mounts ]; then
    exec unshare --mount --propagation private bash "$0" --in-private-mounts "$@"
fi
shift
profile=${1:-hall}

here=$(cd -- "$(dirname -- "$0")" && pwd)
probe_hash=
sampling_hash=
case "$profile" in
    hall)
        read -r target < "$here/hall-ram-output-path.txt"
        [[ $target == "$here"/probe-hall-identity-* ]]
        boot=boot-hall-identity.img
        dtb=salami-hall-identify.dtb
        guard='Hall identification skipped on non-Salami hardware'
        evidence=$target
        ;;
    hall-slider|hall-slider-profile)
        probe=$profile
        profile=hall-slider
        read -r target < "$here/$probe-output-path.txt"
        target=$(realpath -e "$target")
        [[ $target == /opt/salami-build/probe-"$probe"-* ]]
        boot=boot-$probe.img
        dtb=salami-hall-slider-trial.dtb
        guard='Hall slider capture skipped on non-Salami hardware'
        evidence=$here/$probe-evidence
        mkdir -p "$evidence"
        ;;
    haptic)
        haptic=$(realpath -e "$here/../haptic-trial")
        read -r target < "$haptic/haptic-pmic-output-path.txt"
        target=$(realpath -e "$target")
        [[ $target == /opt/salami-build/probe-haptic-pmic-* ]]
        boot=boot-haptic-pmic.img
        dtb=sm8550-oneplus-salami.dtb
        guard='Haptic capture skipped on non-Salami hardware'
        evidence=$haptic/haptic-pmic-evidence
        mkdir -p "$evidence"
        ;;
    nfc|nfc-ndef|nfc-field-ndef)
        nfc=$(realpath -e "$here/../overlay-trial")
        probe=nfc-controller-fast-close
        path_file=$nfc/nfc-fast-close-ram-output-path.txt
        evidence=$nfc/nfc-fast-close-ram-evidence
        case "$profile" in
            nfc-ndef) evidence=$nfc/nfc-ndef-evidence ;;
            nfc-field-ndef)
                probe=nfc-field-ndef
                path_file=$nfc/nfc-field-ndef-output-path.txt
                evidence=$nfc/nfc-field-ndef-evidence
                ;;
        esac
        read -r target < "$path_file"
        target=$(realpath -e "$target")
        [[ $target == /opt/salami-build/probe-"$probe"-* ]]
        boot=boot-$probe.img
        dtb=salami-nfc-trial.dtb
        guard='NFC capture skipped on non-Salami hardware'
        mkdir -p "$evidence"
        ;;
    camera)
        camera=$(realpath -e "$here/../camera-trial")
        read -r target < "$camera/imx890-ram-output-path.txt"
        target=$(realpath -e "$target")
        [[ $target == /opt/salami-build/probe-imx890-identity-* ]]
        boot=boot-imx890-identity.img
        dtb=salami-camera-trial.dtb
        guard='IMX890 capture skipped on non-Salami hardware'
        evidence=$camera/imx890-ram-evidence
        mkdir -p "$evidence"
        ;;
    camera-stream|camera-scene)
        camera=$(realpath -e "$here/../camera-trial")
        probe=imx890-${profile#camera-}
        read -r target < "$camera/$probe-output-path.txt"
        target=$(realpath -e "$target")
        [[ $target == /opt/salami-build/probe-"$probe"-* ]]
        boot=boot-$probe.img
        dtb=salami-camera-trial.dtb
        guard='IMX890 stream capture skipped on non-Salami hardware'
        evidence=$camera/$probe-evidence
        mkdir -p "$evidence"
        ;;
    ssc|ssc-platform|ssc-torch-fault)
        probe=ssc-registry
        evidence=$here/../ssc-registry-evidence
        if [ "$profile" != ssc ]; then
            probe=$profile
            evidence=$here/../$probe-evidence
        fi
        profile=ssc
        read -r target < "$here/../$probe-output-path.txt"
        target=$(realpath -e "$target")
        [[ $target == /opt/salami-build/probe-"$probe"-* ]]
        boot=boot-$probe.img
        dtb=sm8550-oneplus-salami.dtb
        guard='SSC capture skipped on non-Salami hardware'
        if [ "$probe" != ssc-registry ]; then
            probe_hash=$(sed -n 's/^probe-script-sha256=//p' "$target/SOURCES.txt")
            [[ $probe_hash =~ ^[0-9a-f]{64}$ ]]
        fi
        if [ "$probe" = ssc-torch-fault ]; then
            sampling_hash=$(sed -n 's/^sampling-script-sha256=//p' "$target/SOURCES.txt")
            [[ $sampling_hash =~ ^[0-9a-f]{64}$ ]]
        fi
        mkdir -p "$evidence"
        umask 077
        ;;
    *) exit 2 ;;
esac
scratch=$(mktemp -d /tmp/salami-verify-probe.XXXXXXXX)
cleanup() {
    if mountpoint -q "$scratch"; then umount "$scratch"; fi
    rmdir "$scratch"
}
trap cleanup EXIT
mount -t tmpfs -o mode=0700,size=256M tmpfs "$scratch"
(cd "$target" && sha256sum -c SHA256SUMS)
python3 - "$target" "$scratch/Image" "$boot" "$dtb" <<'PY'
import hashlib
from pathlib import Path
import struct
import sys

target, kernel, boot, dtb_name = map(Path, sys.argv[1:])
with (target / boot).open('rb') as stream:
    header = stream.read(4096)
    assert header.startswith(b'ANDROID!')
    length, = struct.unpack_from('<I', header, 8)
    dtb = (target / dtb_name).read_bytes()
    content = stream.read(length)
    assert content.endswith(dtb)
    payload = content[:-len(dtb)]
    digest = hashlib.sha256(payload).hexdigest()
    assert f'kernel-image-sha256={digest}' in (target / 'SOURCES.txt').read_text().splitlines()
    kernel.write_bytes(payload)
PY

fixture_disk=
fixture_dtb=
fragments=()
if [ "$profile" = nfc ]; then
    (cd "$nfc/nfc-ram-fixture" && sha256sum -c SHA256SUMS)
    mkdir "$scratch/fixture"
    install -m 644 "$nfc/nfc-ram-fixture/sn110_test_adapter.ko" "$scratch/fixture/"
    install -m 755 "$nfc/sn110-probe-init.sh" "$scratch/fixture/"
    install -m 755 "$nfc/sn110-transport-init.sh" "$scratch/fixture/"
elif [ "$profile" = nfc-ndef ] || [ "$profile" = nfc-field-ndef ]; then
    bash "$nfc/check-nfc-ram-modules.sh" ndef-fixture
    (cd "$nfc/nfc-ndef-fixture" && sha256sum -c SHA256SUMS)
    mkdir "$scratch/fixture"
    install -m 644 "$nfc/nfc-ndef-fixture/sn110_test_adapter.ko" "$scratch/fixture/"
    if [ "$profile" = nfc-field-ndef ]; then
        install -m 755 "$nfc/sn110-field-ndef-init.sh" "$scratch/fixture/"
    else
        install -m 755 "$nfc/sn110-neard-init.sh" "$scratch/fixture/"
        bash "$nfc/stage-neard.sh" "$scratch/fixture" "$scratch"
    fi
elif [ "$profile" = camera ]; then
    module_dir=$camera/imx890-ram-fixture/${target##*/}
    (cd "$module_dir" && sha256sum -c SHA256SUMS)
    mkdir "$scratch/fixture"
    install -m 644 "$module_dir/imx890_fixture.ko" "$scratch/fixture/"
    install -m 755 "$camera/imx890-ram-init.sh" "$scratch/fixture/"
    fragments=("$camera/id-fixture.dtsi")
elif [[ $profile == camera-stream || $profile == camera-scene ]]; then
    mkdir "$scratch/fixture"
    install -m 755 "$camera/$probe-init.sh" "$scratch/fixture/"
elif [ "$profile" = hall-slider ]; then
    module_dir=$here/hall-slider-fixture/${target##*/}
    (cd "$module_dir" && sha256sum -c SHA256SUMS)
    mkdir "$scratch/fixture"
    install -m 644 "$module_dir/salami_hall_fixture.ko" "$scratch/fixture/"
    install -m 755 "$here/hall-slider-ram-init.sh" "$scratch/fixture/"
    fragments=("$here/fixture.dtsi" "$here/fixture-slider.dtsi")
elif [ "$profile" = haptic ]; then
    module_dir=$haptic/pmic-fixture/${target##*/}
    (cd "$module_dir" && sha256sum -c SHA256SUMS)
    mkdir "$scratch/fixture"
    install -m 644 "$module_dir/salami-haptic-pmic.ko" "$scratch/fixture/"
    install -m 755 "$haptic/pmic-haptic-init.sh" "$scratch/fixture/"
fi
if [ "${#fragments[@]}" -gt 0 ]; then
    dtc=/opt/salami-build/probe-adsp-ssc-smem-20261205T172817Z/work/kernel-build/scripts/dtc/dtc
    qemu-system-aarch64 -machine "virt,dumpdtb=$scratch/virt.dtb" -cpu cortex-a72 -m 768 -smp 2 -nographic -nic none
    "$dtc" -q -I dtb -O dts -o "$scratch/virt.dts" "$scratch/virt.dtb"
    python3 - "$scratch/virt.dts" "${fragments[@]}" <<'PY'
from pathlib import Path
import sys
tree, *fixtures = map(Path, sys.argv[1:])
body, end = tree.read_text().rsplit('};', 1)
assert not end.strip()
tree.write_text(body + ''.join(fixture.read_text() for fixture in fixtures) + '};\n')
PY
    fixture_dtb=$scratch/fixture.dtb
    "$dtc" -q -I dts -O dtb -o "$fixture_dtb" "$scratch/virt.dts"
fi
if [ -d "$scratch/fixture" ]; then
    fixture_disk=$scratch/mock.img
    truncate -s 16M "$fixture_disk"
    mke2fs -q -t ext4 -F -O '^has_journal' -d "$scratch/fixture" "$fixture_disk"
fi

python3 - "$scratch/Image" "$scratch/Image-abi" "$evidence/qemu-module-abi.log" "$profile" "$fixture_disk" "$fixture_dtb" "$probe_hash" "$sampling_hash" <<'PY'
import os
from pathlib import Path
import select
import subprocess
import sys
import time

kernel, abi_kernel, log = map(Path, sys.argv[1:4])
profile, fixture_disk, fixture_dtb, probe_hash, sampling_hash = sys.argv[4:]
# This base ignores QEMU's -append. Change only the command-line literal in a test copy.
image = kernel.read_bytes()
old = b'rdinit=/init loglevel=7 panic=10 oops=panic msm.separate_gpu_kms=1\0'
new = b'rdinit=/bin/sh console=ttyAMA0 loglevel=7 panic=10 oops=panic\0'
assert image.count(old) == 4 and len(new) <= len(old)
abi_kernel.write_bytes(image.replace(old, new.ljust(len(old), b'\0')))
command = ['qemu-system-aarch64', '-machine', 'virt', '-cpu', 'cortex-a72', '-m', '768',
           '-smp', '2', '-kernel', str(abi_kernel),
           '-nographic', '-serial', 'stdio', '-monitor', 'none', '-nic', 'none', '-no-reboot']
guest = (
    b'/bin/busybox mount -t proc proc /proc && /bin/busybox mount -t sysfs sysfs /sys '
    b'&& /bin/busybox insmod /lib/salami-hall-identify.ko '
    b'&& [ -d /sys/module/salami_hall_identify ] '
    b'&& /bin/busybox rmmod salami_hall_identify '
    b'&& [ ! -d /sys/module/salami_hall_identify ] '
    b"&& printf 'SALAMI_HALL_MODULE_%s\\n' ABI_PASS; /bin/busybox poweroff -f\n"
)
marker = b'SALAMI_HALL_MODULE_ABI_PASS'
if fixture_disk:
    command += ['-device', 'qemu-xhci,id=xhci',
                '-drive', f'if=none,id=testusb,format=raw,readonly=on,file={fixture_disk}',
                '-device', 'usb-storage,bus=xhci.0,drive=testusb']
    mount_fixture = (
        b'/bin/busybox --install -s /bin; '
        b'mount -t proc proc /proc && mount -t sysfs sysfs /sys && mount -t devtmpfs devtmpfs /dev '
        b'|| /bin/busybox poweroff -f; '
        b'for n in 1 2 3 4 5 6 7 8 9 10 11 12; do [ ! -b /dev/sda ] || break; sleep 1; done; '
        b'mkdir -p /run /fixture && mount -t ext4 -o ro,noload /dev/sda /fixture '
    )
if profile == 'nfc':
    guest = mount_fixture + (
        b'&& ln -s /fixture/sn110_test_adapter.ko /nci/sn110_test_adapter.ko '
        b'&& exec /bin/sh /fixture/sn110-probe-init.sh; /bin/busybox poweroff -f\n'
    )
    marker = b'SALAMI_SN110_TRANSPORT_QEMU_PASS'
if profile == 'nfc-ndef':
    guest = mount_fixture + b'&& exec /bin/sh /fixture/sn110-neard-init.sh; /bin/busybox poweroff -f\n'
    marker = b'SALAMI_SN110_NDEF_QEMU_PASS'
if profile == 'nfc-field-ndef':
    guest = mount_fixture + b'&& exec /bin/sh /fixture/sn110-field-ndef-init.sh; /bin/busybox poweroff -f\n'
    marker = b'SALAMI_SN110_FIELD_NDEF_QEMU_PASS'
if profile == 'camera':
    command += ['-dtb', fixture_dtb]
    guest = mount_fixture + b'&& exec /bin/sh /fixture/imx890-ram-init.sh; /bin/busybox poweroff -f\n'
    marker = b'SALAMI_IMX890_PROBE_QEMU_PASS'
if profile == 'hall-slider':
    command += ['-dtb', fixture_dtb]
    guest = mount_fixture + b'&& exec /bin/sh /fixture/hall-slider-ram-init.sh; /bin/busybox poweroff -f\n'
    marker = b'SALAMI_HALL_SLIDER_QEMU_PASS'
if profile == 'haptic':
    guest = mount_fixture + b'&& exec /bin/sh /fixture/pmic-haptic-init.sh; /bin/busybox poweroff -f\n'
    marker = b'SALAMI_HAPTIC_PMIC_QEMU_PASS'
if profile == 'camera-stream':
    guest = mount_fixture + b'&& exec /bin/sh /fixture/imx890-stream-init.sh; /bin/busybox poweroff -f\n'
    marker = b'SALAMI_IMX890_STREAM_QEMU_PASS'
if profile == 'camera-scene':
    guest = mount_fixture + b'&& exec /bin/sh /fixture/imx890-scene-init.sh; /bin/busybox poweroff -f\n'
    marker = b'SALAMI_IMX890_SCENE_QEMU_PASS'
if profile == 'ssc':
    platform_check = b''
    if probe_hash:
        platform_check = (
            b"&& printf '%s  %s\\n' " + probe_hash.encode() + b' /bin/salami-ssc-evidence '
            b'| /bin/busybox sha256sum -c '
            b'&& /bin/busybox mkdir /ssc-debug-test '
            b'&& /bin/busybox mount -t debugfs -o ro,nodev,nosuid,noexec debugfs /ssc-debug-test '
            b'&& /bin/busybox umount /ssc-debug-test '
            b"&& printf 'SSC script hash and read-only debugfs verified\\n' "
        )
    if sampling_hash:
        platform_check += (
            b"&& printf '%s  %s\\n' " + sampling_hash.encode() + b' /bin/salami-ssc-sampling '
            b'| /bin/busybox sha256sum -c '
        )
    guest = (
        b'/bin/busybox test -x /bin/salami-ssc-evidence '
        b'&& /bin/busybox test -r /bin/salami-ssc-sampling '
        b'&& /bin/busybox test ! -e /bin/salami-usb-export '
        b"&& printf '%s  %s\\n' 305f3218299b52831fc3db17a05fc762ec8aa9784be2439f968d0caa6db32d7d "
        b'/opt/salami-ssc/config/sensors/config/json.lst | /bin/busybox sha256sum -c '
        + platform_check +
        b'&& /opt/salami-ssc/bin/ld.so --library-path /opt/salami-ssc/lib '
        b'/opt/salami-ssc/bin/ssccli --version '
        b"&& printf 'SALAMI_SSC_STOCK_REGISTRY_%s\\n' PASS; /bin/busybox poweroff -f\n"
    )
    marker = b'SALAMI_SSC_STOCK_REGISTRY_PASS'
deadline = time.monotonic() + 90
with log.open('wb') as trace, subprocess.Popen(command, stdin=subprocess.PIPE,
                                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as vm:
    boot = b''
    sent = False
    passed = False
    try:
        while time.monotonic() < deadline:
            if not select.select([vm.stdout], [], [], max(0, deadline - time.monotonic()))[0]:
                break
            data = os.read(vm.stdout.fileno(), 65536)
            if not data:
                break
            trace.write(data)
            trace.flush()
            boot += data
            if not sent and b'Run /bin/sh as init process' in boot:
                vm.stdin.write(guest)
                vm.stdin.flush()
                sent = True
            if marker in boot:
                passed = True
            boot = boot[-65536:]
        assert passed and vm.wait(timeout=5) == 0, f'QEMU module ABI test failed: {log}'
    finally:
        if vm.poll() is None:
            vm.kill()
PY
grep -aE 'SALAMI_(HALL_MODULE_ABI|HALL_SLIDER_QEMU|HAPTIC_PMIC_QEMU|NFC_PROBE_QEMU|SN110_NDEF_QEMU|SN110_FIELD_NDEF_QEMU|IMX890_PROBE_QEMU|IMX890_STREAM_QEMU|IMX890_SCENE_QEMU|SSC_STOCK_REGISTRY)_PASS' "$evidence/qemu-module-abi.log"
if [ "$profile" = nfc-ndef ]; then
    grep -aE 'NFC neard|Power down' "$evidence/qemu-module-abi.log"
    grep -aFq 'Power down' "$evidence/qemu-module-abi.log"
    exit 0
fi
if [ "$profile" = nfc ]; then
    grep -aF 'SALAMI_NFC_PROBE_QEMU_PASS' "$evidence/qemu-module-abi.log"
    grep -aF 'SALAMI_SN110_TRANSPORT_QEMU_PASS' "$evidence/qemu-module-abi.log"
    awk -F= '/NXP fault-disable duration-ms=/ { measured = 1; if ($NF + 0 >= 2500) failed = 1; print }
            /wait_for_completion_interruptible_timeout/ { failed = 1 }
            END { exit (!measured || failed) }' "$evidence/qemu-module-abi.log"
fi

mkdir -p "$scratch/sentinel"/{etc,sbin}
printf 'Salami Hall QEMU sentinel\n' > "$scratch/sentinel/etc/salami-phosh-release"
cat > "$scratch/sentinel/sbin/init" <<'GUEST'
#!/bin/busybox sh
echo SALAMI_HALL_FORBIDDEN_ROOT_SWITCH
/bin/busybox poweroff -f
GUEST
chmod 755 "$scratch/sentinel/sbin/init"
media=$scratch/sentinel.img
truncate -s 64M "$media"
sfdisk --quiet --no-reread --no-tell-kernel "$media" <<'GPT'
label: gpt
unit: sectors

start=2048, size=126976, type=linux, name="salami_phosh_usb"
GPT
mke2fs -q -t ext4 -F -b 4096 -d "$scratch/sentinel" -E offset=1048576 "$media" 15872
before=$(sha256sum "$media")

log=$evidence/qemu-ram-watchdog.log
clock=${SALAMI_QEMU_WATCHDOG_SHIFT:-3}
clock_args=(-accel tcg,thread=single -icount "shift=$clock,sleep=off")
limit=130s
if [[ $clock == realtime ]]; then
    clock_args=()
    limit=320s
fi
timeout --kill-after=3s "$limit" qemu-system-aarch64 -machine virt -cpu cortex-a72 -m 768 -smp 2 \
    "${clock_args[@]}" \
    -kernel "$scratch/Image" -append console=ttyAMA0 \
    -device qemu-xhci,id=xhci -drive if=none,id=rootusb,format=raw,file="$media" \
    -device usb-storage,bus=xhci.0,drive=rootusb -nographic -serial stdio -monitor none -nic none -no-reboot \
    > "$log" 2>&1
grep -aE 'Run /init as init process|capture skipped|identification skipped|reboot: Restarting system' "$log"
grep -aFq "$guard" "$log"
grep -aEq 'sda: sda1' "$log"
if grep -aEq 'EXT4-fs \(sda1\).*mount|salami: switching to|FORBIDDEN_ROOT_SWITCH|Kernel panic' "$log"; then exit 1; fi
python3 - "$log" <<'PY'
from pathlib import Path
import re
import sys

log = Path(sys.argv[1]).read_text(errors='replace')
start, end = [float(re.search(r'\[\s*(\d+\.\d+)\]\s+' + message, log)[1])
              for message in ('Run /init as init process', 'reboot: Restarting system')]
assert 179 <= end - start <= 190, (start, end)
print(f'Watchdog restarted the VM {end - start:.2f} guest seconds after /init')
PY
test "$(sha256sum "$media")" = "$before"
printf 'Same-name USB sentinel matched SHA-256 before and after the RAM probe\n'
