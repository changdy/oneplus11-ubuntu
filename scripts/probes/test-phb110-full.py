#!/usr/bin/env python3
"""Exercise full -> link6 or IRQ trial -> full on the same synthetic PHB110 root."""
import io
import os
from pathlib import Path
import runpy
import shutil
import sys
import tempfile

import phb110_qemu as v

HERE = Path(__file__).resolve().parent
VOICE = runpy.run_path(str(HERE / "test-phb110-usb-voice.py"))
LAB = VOICE["lab"]
PAIR = VOICE["pair"]
RELEASE = "7.3.5-salami-phosh-adsp-rpmh-trial"
INIT = r"""#!/bin/sh
set -eu
trap 'echo UFS-QEMU FAIL; /bin/busybox poweroff -f' EXIT
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
test "$(uname -r)" = 7.3.5-salami-phosh-adsp-rpmh-trial
mods=/usr/lib/modules/$(uname -r)
expected=$(cat /etc/expected)
if [ -f /etc/full-pass ]; then expected=$(cat /etc/return); fi
cmp "/etc/$expected.pair" /run/salami-usb-voice/active
(cd /usr/lib/salami; sha256sum -c "/etc/$expected.runtime" >/dev/null)
sha256sum -c "/etc/$expected.lab"
wrapper=/usr/local/lib/salami/phb110-dockerd
# Exercise bridge networking only on the two pinned full images.
sed 's|exec /usr/bin/dockerd|exec /bin/echo dockerd|' "$wrapper" > /run/selection
if [ "$expected" = link6 ]; then
    test "$(sh /run/selection -H fd://)" = "dockerd -H fd://"
    test ! -e /run/salami-full
    test ! -e "$mods/kernel/net/netfilter/nf_nat.ko"
    test -e "$mods/stock-marker"
    echo PHB110_LINK6_RETURN_PASS
    trap - EXIT
    /bin/busybox poweroff -f
    exit
fi
grep -Fq " $mods tmpfs ro," /proc/mounts
test ! -e "$mods/stock-marker"
(cd /run/salami-full; sha256sum -c module.sha256 >/dev/null)
if [ "$expected" = trial ]; then
    test "$(sh /run/selection -H fd://)" = "dockerd -H fd://"
    echo ok > /etc/full-pass
    sync
    echo PHB110_TRIAL_LEGACY_PASS
    trap - EXIT
    /bin/busybox poweroff -f
    exit
fi
test "$(sh /run/selection -H fd://)" = "dockerd -H fd:// --config-file /usr/local/lib/salami/docker-defaults.json"
echo ' ' >> /etc/docker/daemon.json
test "$(sh /run/selection -H fd://)" = "dockerd -H fd://"
sed -i '$d' /etc/docker/daemon.json
export SALAMI_DOCKER_WRAPPER="$wrapper"
for name in nf_tables nf_nat nft_nat nft_fib_ipv4 nft_fib_ipv6 nft_masq nf_conntrack_netlink bridge veth; do
    modprobe "$name"
    test -d "/sys/module/$name"
done
echo PHB110_MODULES_PASS
echo ok > /etc/full-pass
sync
exec /bin/sh /usr/local/sbin/docker-guest
"""


def guest(tmp, root, base, arm, boots):
    (first, pkg), (second, fallback) = boots
    tree = tmp / "tree"
    v.run("cp", "-a", root, tree)
    for relative in ("etc", "usr/sbin", "usr/lib", "usr/local", "usr/bin"):
        path = tree / relative
        assert path.resolve() == path and path.is_dir()
    assert (tree / "bin").resolve() == tree / "usr/bin"
    assert (tree / "sbin").resolve() == tree / "usr/sbin"
    for name in ("dev", "sys", "proc", "run"):
        (tree / name).mkdir(exist_ok=True)
    init = tree / "usr/sbin/init"
    init.unlink(missing_ok=True)
    init.write_text(INIT)
    init.chmod(0o755)
    local = tree / "usr/local/sbin"
    local.mkdir(exist_ok=True)
    config = HERE.parents[1] / "config"
    (tree / "etc/docker").mkdir(exist_ok=True)
    shutil.copyfile(config / "docker-daemon-no-bridge.json", tree / "etc/docker/daemon.json")
    lib = tree / "usr/local/lib/salami"
    lib.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(HERE.parent / "peripherals/phb110-dockerd.sh", lib / "phb110-dockerd")
    (lib / "phb110-dockerd").chmod(0o755)
    (lib / "docker-defaults.json").write_text('{"exec-opts":["native.cgroupdriver=cgroupfs"]}\n')
    for source, target in [("qemu-guest.sh", "docker-guest"),
                           ("verify-rules.sh", "salami-netfilter-transactions")]:
        shutil.copyfile(HERE / "docker-nat" / source, local / target)
        (local / target).chmod(0o755)
    shutil.copytree(HERE.parents[1] / "config/phb110-iris-v3", tree, dirs_exist_ok=True)
    (tree / "SHA256SUMS").rename(tree / "usr/local/lib/salami-iris-boot/SHA256SUMS")
    (tree / "etc/salami-userdata-build").write_bytes(v.BUILD_ID)
    (tree / "etc/expected").write_text(first + "\n")
    (tree / "etc/return").write_text(second + "\n")
    wants = tree / "etc/systemd/system/sysinit.target.wants"
    wants.mkdir(exist_ok=True)
    (wants / "salami-iris-boot.service").symlink_to("../salami-iris-boot.service")
    shutil.copytree(pkg / "installed", tree, dirs_exist_ok=True)
    top = "usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin"
    shutil.copyfile(arm / top, tree / top)
    old = tree / "usr/lib/modules" / RELEASE
    old.mkdir(parents=True)
    (old / "stock-marker").touch()
    for name, relative in LAB["paths"].items():
        target = tree / LAB["drivers"] / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(v.BUILD / "regression-20261212/pair-mdss-1/reference" / name, target)
    qcom = "kernel/sound/soc/qcom"
    for line in (fallback / "combined/base/usr/lib/salami/voice/stock.sha256").read_text().splitlines():
        digest, path = line.split()
        if qcom in path:
            source = base / "work/kernel-build" / path.split("/kernel/", 1)[1]
            (tree / path).parent.mkdir(parents=True, exist_ok=True)
            v.run("aarch64-linux-gnu-strip", "--strip-debug", "-o", tree / path, source)
            assert v.digest((tree / path).read_bytes()) == digest
    for name, folder in boots:
        shutil.copyfile(folder / "combined/pair", tree / f"etc/{name}.pair")
        shutil.copyfile(folder / "combined/runtime.sha256", tree / f"etc/{name}.runtime")
        lines = [f"{v.digest((folder / 'kernel.notes').read_bytes())}  /sys/kernel/notes"]
        for driver, relative in LAB["paths"].items():
            lines.append(f"{v.digest((folder / 'modules' / driver).read_bytes())}  /{LAB['drivers']}/{relative}")
        (tree / f"etc/{name}.lab").write_text("\n".join(lines) + "\n")
    disk = tmp / "root.ext4"
    with disk.open("xb") as fd:
        fd.truncate(1536 * 1024**2)
    v.run("mke2fs", "-q", "-F", "-t", "ext4", "-b", "4096", "-d", tree, disk)
    return disk


def test(base, pkg, fallback, arm, docker, out, *, irq_return=False):
    out.mkdir(mode=0o700)
    if irq_return:
        assert (pkg / "irq-trial").read_text().strip() in ("--irq-watch", "--irq-split")
        v.run("sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS", cwd=pkg)
        manifest = "phb110-full-20261215.sha256"
        first = "trial"
        if v.digest((pkg / "guard-trial/boot.img").read_bytes()) == (
                "295225e10b806e48ffc9ac9b4d432e9b8a541e752c853c0932104f6d9e233c3e"):
            first = "split"
        boots = [(first, pkg), ("full", fallback)]
    else:
        manifest = "phb110-link6.sha256"
        boots = [("full", pkg), ("link6", fallback)]
    v.run("sha256sum", "--strict", "--quiet", "-c", HERE.parents[1] / "config" / manifest, cwd=fallback)
    tools = base / "work/kernel-build/scripts/dtc"
    with tempfile.TemporaryDirectory(dir=out) as name:
        tmp = Path(name)
        root = guest(tmp, docker, base, arm, boots)
        for index, (label, folder) in enumerate(boots):
            kernel, cpio = VOICE["checked_payload"](folder, tmp, label)
            virt, tagged = tmp / "virt.dtb", tmp / (label + ".dtb")
            v.run("qemu-system-aarch64", "-machine", f"virt,dumpdtb={virt}", "-cpu", "cortex-a72",
                  "-smp", "2", "-m", "1024", "-nodefaults", "-nic", "none", "-display", "none",
                  "-monitor", "none", "-serial", "stdio", "-kernel", kernel, timeout=20)
            pair = (folder / "combined/pair").read_text().strip()
            tree = (folder / "salami.dtb").read_bytes()
            PAIR["builtin"](kernel.read_bytes(), folder / "kernel-build-upper/System.map", tree)
            assert pair.encode() in tree
            PAIR["attach"](tools, virt, tagged, pair)
            layout = v.archive_member(cpio, "etc/ufs-layout")
            if index == 0:
                disks = v.prepare_disks(tmp, layout, root, root, io.StringIO())[0]
                views = v.overlays(tmp, "paired", disks)
                original = layout
            else:
                assert original == layout
            if label in ("full", "split"):
                markers = ["PHB110_MODULES_PASS", "SALAMI_DOCKER_BRIDGE_MASQUERADE_PASS",
                           "SALAMI_DOCKER_BRIDGE_DNAT_PASS", "SALAMI_DOCKER_NAT_PASS"]
            elif label == "trial":
                markers = ["PHB110_TRIAL_LEGACY_PASS"]
            else:
                markers = ["PHB110_LINK6_RETURN_PASS"]
            output = v.boot(kernel, views, out, label, 480, dtb=tagged)
            v.verify_maps(views, out, label, positive=True)
            assert not any(x in output for x in ("Oops:", "WARNING: CPU", "BUG:", "SALAMI_DOCKER_NAT_FAIL"))
            for marker in markers:
                assert marker in output.splitlines(), marker
                print("PASS", marker, flush=True)


if __name__ == "__main__":
    irq_return = len(sys.argv) == 8 and sys.argv[-1] == "--irq-return"
    if not __debug__ or (len(sys.argv) != 7 and not irq_return):
        sys.exit("Usage: test-phb110-full.py BASE FIRST RETURN ARM64_ROOT DOCKER_ROOT NEW_OUTPUT [--irq-return]")
    os.umask(0o077)
    test(*[Path(p).resolve() for p in sys.argv[1:7]], irq_return=irq_return)
