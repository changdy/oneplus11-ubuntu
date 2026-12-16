#!/usr/bin/env python3
"""Exercise the packaged server RAM boot on six disposable PHB110 GPT fixtures."""
import io
import os
from pathlib import Path
import shutil
import struct
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import phb110_qemu as vm


INIT = r"""#!/bin/sh
set -eu
export PATH=/bin
/bin/busybox --install -s /bin
exec >/dev/console 2>&1
trap 'echo "UFS-QEMU FAIL"; poweroff -f' EXIT
set -x
trial=/run/salami-userdata-trial
units=/etc/systemd/system
test "$(uname -r)" = '@RELEASE@'
test "$(cat "$trial/boot-id")" = '@TRIAL@'
grep -q ' / overlay rw,' /proc/mounts
grep -q " $trial/lower ext4 ro," /proc/mounts
set -- /sys/block/vd?
test "$#" = 6
for disk do test "$(cat "$disk/ro")" = 1; done
test -d /sys/module/salami_trial_reset
test "$(readlink "$units/default.target")" = /usr/lib/systemd/system/multi-user.target
test "$(readlink "$units/rmtfs.service")" = /dev/null
grep -Fxq OnBootSec=180s "$units/timers.target.wants/salami-rpmh-trial-return.timer"
grep -Fq -- '--data-root=/run/salami-server/docker' "$units/docker.service.d/99-salami-server.conf"
grep -Fq -- '--root /run/salami-server/containerd' "$units/containerd.service.d/99-salami-server.conf"
grep -Fxq 'ListenStream=127.0.0.1:9090' "$units/cockpit.socket.d/90-salami.conf"
grep -Eq '^group:[[:space:]]+files systemd$' /etc/nsswitch.conf
test -s /usr/lib/aarch64-linux-gnu/libnss_systemd.so.2
grep -Fq 'path = /run/salami-server/share' /etc/samba/smb.conf
for lib in libndr-krb5pac.so.0 libwbclient.so.0 libsmbclient.so.0 libsamba-util.so.0; do
    test -s "/usr/lib/aarch64-linux-gnu/$lib"
done
for program in /usr/bin/wg /usr/sbin/smbd /usr/sbin/mount.cifs /usr/share/samba/is-configured \
    /usr/lib/cockpit/cockpit-tls /usr/bin/cockpit-bridge /usr/lib/systemd/system-generators/zram-generator
do test -x "$program"; done
@MODULES@
for mod in wireguard cifs zram; do test -d "/sys/module/$mod"; done
echo volatile >/etc/server-test
test -f "$trial/upper/etc/server-test"
test ! -e "$trial/lower/etc/server-test"
set +x
trap - EXIT
echo SERVER_RAM_PASS
poweroff -f
"""


def fixture(tmp, build, trial):
    root = tmp / "root"
    for name in ("bin", "sbin", "etc", "proc", "sys", "dev", "run", "usr"):
        (root / name).mkdir(parents=True)
    shutil.copyfile(build / "work/initramfs/busybox", root / "bin/busybox")
    (root / "bin/busybox").chmod(0o755)
    (root / "bin/sh").symlink_to("busybox")
    work = build / "work"
    release = (work / "kernel-build/include/config/kernel.release").read_text().strip()
    ident = (trial / "build-id.txt").read_text().strip()
    vm.need(release.endswith("-server") and ident.startswith("server-rpmh-ram-"), "wrong candidate")
    modules = {}
    for module in ("wireguard", "cifs", "zram"):
        listing = vm.run("modprobe", "-d", work / "rootfs", "-S", release, "--show-depends",
                         module, capture_output=True, text=True).stdout
        for line in listing.splitlines():
            if line.startswith("insmod "):
                relative = Path(line.split()[1]).resolve().relative_to(work / "rootfs/usr/lib/modules" / release)
                modules[relative] = f"insmod /usr/lib/modules/{release}/{relative}"
    init = INIT.replace("@RELEASE@", release).replace("@TRIAL@", ident)
    (root / "sbin/init").write_text(init.replace("@MODULES@", "\n".join(modules.values())))
    (root / "sbin/init").chmod(0o755)
    good, wrong = tmp / "good.ext4", tmp / "wrong.ext4"
    for disk, marker in ((good, vm.BUILD_ID), (wrong, b"mismatched\n")):
        (root / "etc/salami-userdata-build").write_bytes(marker)
        vm.run("truncate", "-s", "48M", disk)
        vm.run("mkfs.ext4", "-q", "-F", "-d", root, disk)
    return good, wrong


def main(trial, build, out):
    os.umask(0o077)
    out.mkdir()
    vm.run("sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS", cwd=trial)
    vm.run("cmp", trial / "kernel.config", build / "artifacts/kernel.config")
    vm.run("cmp", trial / "salami.dtb", build / "work/kernel-build/arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb")
    image = trial / "Image-rpmh-ram"
    with (trial / "boot-rpmh-ram.img").open("rb") as boot:
        header = boot.read(4096)
        vm.need(header[:8] == b"ANDROID!" and struct.unpack_from("<I", header, 40)[0] == 4,
                "expected Android v4 boot image")
        size, ramdisk = struct.unpack_from("<II", header, 8)
        vm.need(ramdisk == 0 and boot.read(size) == image.read_bytes() + (trial / "salami.dtb").read_bytes(),
                "Android boot payload mismatch")
    with tempfile.TemporaryDirectory(dir=out) as temp:
        tmp = Path(temp)
        good, wrong = fixture(tmp, build, trial)
        normal, alternatives, _ = vm.prepare_disks(tmp, (trial / "ufs-layout").read_bytes(),
                                                   good, wrong, io.StringIO())
        for case, expected in (("normal", "SERVER_RAM_PASS"), ("wrong-root", "REJECT installed Ubuntu build"),
                               ("wrong-gpt", "REJECT LUN 5 GPT mismatch")):
            disks = normal.copy()
            if case in alternatives:
                lun, disk = alternatives[case]
                disks[lun] = disk
            layers = vm.overlays(tmp, case, disks)
            log = vm.boot(image, layers, out, case, 180)
            vm.verify_maps(layers, out, case, positive=False)
            vm.need(expected in log and ("UFS-TRIAL ACCEPT " in log) == (case == "normal"),
                    f"unexpected {case} result, see {case}.log")
            print(f"{case} PASS, no writes on six disks", flush=True)


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit("Usage: test-ram.py RAM_BUILD PHOSH_SERVER_BUILD NEW_OUTPUT")
    main(*(Path(arg).resolve() for arg in sys.argv[1:]))
