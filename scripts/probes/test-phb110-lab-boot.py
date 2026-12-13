#!/usr/bin/env python3
"""Boot the packaged Image on virt with six local qcow2 overlays and a small synthetic ext4.
Run from the repo. Uses the existing private GPT fixtures and simulator in build/.
No host devices, networking, real root filesystem or phone operations.
"""
from pathlib import Path
import io
import os
import shutil
import struct
import sys
import tempfile

if not __debug__:
    raise RuntimeError("Keep assertions enabled")
os.umask(0o077)
repo = Path.cwd()
sys.path.insert(0, str(repo / "build/ufs-installed-qemu-20261212"))
import verify as v

drivers = "usr/lib/modules/7.3.5-salami-phosh-adsp-rpmh-trial/kernel/drivers"
paths = {"msm.ko": "gpu/drm/msm/msm.ko", "qcom-iris.ko": "media/platform/qcom/iris/qcom-iris.ko"}


def make_guest(tmp, busybox, rev, pkg, wrong=False):
    dest = tmp / ("bad" if wrong else "ok")
    tree = dest / "root"
    shutil.copytree(repo / "config/phb110-iris-v3", tree)
    (tree / "SHA256SUMS").rename(tree / "usr/local/lib/salami-iris-boot/SHA256SUMS")
    for name in ("bin", "dev", "proc", "run", "sbin", "sys"):
        (tree / name).mkdir()
    bb = tree / "bin/busybox"
    bb.write_bytes(busybox)
    bb.chmod(0o755)
    (tree / "bin/sh").symlink_to("busybox")
    (tree / "etc/salami-userdata-build").write_bytes(v.BUILD_ID)
    wants = tree / "etc/systemd/system/sysinit.target.wants"
    wants.mkdir()
    (wants / "salami-iris-boot.service").symlink_to("../salami-iris-boot.service")
    checks = []
    for name, relative in paths.items():
        path = tree / drivers / relative
        path.parent.mkdir(parents=True)
        shutil.copyfile(repo / "build/regression-20261212/pair-mdss-1/reference" / name, path)
        checks.append(f"{v.digest((pkg / 'modules' / name).read_bytes())}  /{drivers}/{relative}")
    if wrong:
        (tree / "usr/local/lib/salami-iris-boot/identify").unlink()
    checks.append(f"{v.digest((pkg / 'kernel.notes').read_bytes())}  /sys/kernel/notes")
    (tree / "etc/lab-checks").write_text("\n".join(checks) + "\n")
    init = tree / "sbin/init"
    init.write_text("""#!/bin/sh
export PATH=/bin
/bin/busybox --install -s /bin
trap 'echo UFS-QEMU FAIL; /bin/busybox poweroff -f' EXIT
set -eu
sha256sum -c /etc/lab-checks
sh -n /run/salami-boot-modules/iris-stage
grep -q 'ExecStart=/bin/sh /run/salami-boot-modules/iris-stage' /run/systemd/system/salami-iris-boot.service.d/90-mm-boot.conf
grep -q ' / ext4 rw,' /proc/mounts
echo ok >/etc/test-write
sync
echo PHB110-LAB-PASS-""" + rev + """
trap - EXIT
poweroff -f
""")
    init.chmod(0o755)
    fs = dest / "synthetic.ext4"
    with fs.open("xb") as fd:
        fd.truncate(64 * 1024**2)
    v.run("mke2fs", "-q", "-F", "-t", "ext4", "-b", "4096", "-E",
          "lazy_itable_init=0,lazy_journal_init=0", "-d", tree, fs)
    return fs


def check(pkg, rev, out, negatives):
    v.run("sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS", cwd=pkg)
    boot = (pkg / ("lab-" + rev) / "boot.img").read_bytes()
    assert boot[:8] == b"ANDROID!" and len(boot) == 201326592
    size, rd = struct.unpack_from("<II", boot, 8)
    assert not rd and struct.unpack_from("<I", boot, 40)[0] == 4
    payload = boot[4096:4096+size]
    dtb = (pkg / "salami.dtb").read_bytes()
    assert v.digest(dtb) == "150f4551fe3f8f3118772d75a348bcd9d00a5c18d18afddc25448b40973524d7"
    assert payload.endswith(dtb) and payload == (pkg / ("lab-" + rev) / "Image").read_bytes()
    out.mkdir(mode=0o700)
    print(rev, "packaged boot", v.digest(boot), flush=True)
    with tempfile.TemporaryDirectory(dir=out) as temp:
        tmp = Path(temp)
        kernel, cpio = v.extract_image(payload[:-len(dtb)], tmp, rev)
        assert cpio == (pkg / "fixed.cpio").read_bytes()
        assert v.archive_member(cpio, "bin/userdata-root") == (pkg / "handoff").read_bytes()
        for f in paths:
            assert v.archive_member(cpio, "etc/boot-" + f) == (pkg / "modules" / f).read_bytes()
        busybox = v.archive_member(cpio, "bin/busybox")
        layout = v.archive_member(cpio, "etc/ufs-layout")
        valid = make_guest(tmp, busybox, rev, pkg)
        wrong = make_guest(tmp, busybox, rev, pkg, wrong=True)
        disks, alt, _ = v.prepare_disks(tmp, layout, valid, wrong, io.StringIO())

        def test(label, image, marker, ok):
            result = v.boot(kernel, image, out, label, 120)
            assert marker in result, result[-550:]
            assert ("MM pair active" in result) == ok
            assert "WARNING: CPU" not in result and "Oops:" not in result
            v.verify_maps(image, out, label, positive=ok)
            print("PASS", rev, label, marker, "write map checked", flush=True)

        overlay = v.overlays(tmp, "start", disks)
        test("start", overlay, "PHB110-LAB-PASS-" + rev, True)
        if negatives:
            test("again", overlay, "PHB110-LAB-PASS-" + rev, True)
            for label, marker in (("wrong-gpt", "REJECT LUN 5 GPT mismatch"),
                                  ("wrong-root", "REJECT MM boot inputs or installed Iris v3")):
                lun, disk = alt[label]
                test(label, v.overlays(tmp, label, {**disks, lun: disk}), marker, False)


if __name__ == "__main__":
    pkg, rev, out = sys.argv[1:4]
    assert rev in ("A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P")
    check(Path(pkg).resolve(), rev, Path(out).resolve(), "--extra" in sys.argv[4:])
