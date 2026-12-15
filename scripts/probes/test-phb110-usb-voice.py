#!/usr/bin/env python3
"""Boot actual PHB110 USB payloads on isolated virt disks. No device or network access."""
import io
import os
from pathlib import Path
import runpy
import shutil
import struct
import sys
import tempfile

import phb110_qemu as v

HERE = Path(__file__).resolve().parent
lab = runpy.run_path(str(HERE / "test-phb110-lab-boot.py"))
pair = runpy.run_path(str(HERE.parent / "peripherals/phb110-voice-pair.py"))
ORIGINAL = pair["OLD_NOTES"]

# Run only on the synthetic guest, after a successful boot of the real payload.
# A non-recursive bind sees the underlying package files without the five views.
FAULTS = r"""
step=0
mount() {
    step=$((step+1))
    echo "$step" >/run/step
    if test "$step" = "$FAIL_AT"; then
        /bin/busybox mount -o bind /no-such-file "$4"
    else
        /bin/busybox mount "$@"
    fi
}
umount() {
    if test "$FAIL_CLEANUP" = 1 && test "$1" = /newroot/usr/lib/salami/voice; then
        /bin/busybox umount /no-such-mount
    else
        /bin/busybox umount "$@"
    fi
}
"""
ROLLBACK = r"""
cmp /etc/expected-pair "$ram/active"
mkdir /newroot
mount -o bind / /newroot
report() { echo "$*" >/run/outcome; }
diagnostics() { exit 1; }
export FAIL_AT FAIL_CLEANUP
for FAIL_CLEANUP in 0 1; do
    for FAIL_AT in 1 2 3 4 5 6 7 8 9 10; do
        if test "$FAIL_CLEANUP" = 1 && test "$FAIL_AT" != 10; then continue; fi
        mount -t tmpfs tmpfs /run
        . /etc/voice-hook
        test "$(cat /run/step)" = "$FAIL_AT"
        test ! -e "$ram/active"
        if test "$FAIL_CLEANUP" = 1; then
            grep -q 'rollback incomplete' /run/outcome
            for unit in salami-voice-prepare salami-voice-router; do
                test "$(readlink "/run/systemd/system/$unit.service")" = /dev/null
            done
            grep -Fq " /newroot$lib/voice tmpfs " /proc/mounts
            umount "/newroot$lib/voice"
        else
            grep -q 'original package views retained' /run/outcome
            test ! -e /run/systemd/system
        fi
        if grep -Fq " /newroot$lib/voice" /proc/mounts; then exit 1; fi
        (cd /newroot; sha256sum -c /etc/installed.sha256 >/dev/null)
        umount /run
        echo "PHB110-FAULT-$FAIL_AT-$FAIL_CLEANUP"
    done
done
umount /newroot
echo PHB110-PAIR-ROLLBACK
trap - EXIT
poweroff -f
"""

INIT = r"""#!/bin/sh
export PATH=/bin
/bin/busybox --install -s /bin
trap 'echo UFS-QEMU FAIL; /bin/busybox poweroff -f' EXIT
set -eu
cd /
lib=/usr/lib/salami
state=/var/lib/salami-voice/pending
ram=/run/salami-usb-voice
expected=$(cat /etc/expected)
notes=$(sha256sum /sys/kernel/notes)
if [ "${notes%% *}" = @OLD@ ]; then
    expected=RETURN
    test ! -e "$ram"
    sha256sum -c /etc/installed.sha256 >/dev/null
else
    sha256sum -c /etc/lab-checks
fi
test ! -e /run/salami-voice-ready
test ! -e "$state" || test "$expected" = PENDING
case "$expected" in
    ROLLBACK)
        @ROLLBACK@ ;;
    COMBINED)
        cmp /etc/expected-pair "$ram/active"
        for item in voice voice-audio voice-monitor voice-handoff voice-uplink; do
            grep -Fq " $lib/$item tmpfs ro," /proc/mounts
        done
        (cd "$lib"; sha256sum -c /etc/runtime.sha256)
        state=$ram/pending
        @GADGET@
        ;;
    USB)
        (cd "$lib"; sha256sum -c /etc/runtime.sha256)
        test ! -e "$ram" ;;
    RETURN)
        test -f /etc/test-write ;;
    *)
        test ! -e "$ram/active"
        if grep -Fq " $lib/voice" /proc/mounts; then exit 1; fi
        if "$lib/voice/prepare" --check; then exit 1; fi
        test ! -e /run/salami-voice-ready
        test ! -e "$state" || test "$expected" = PENDING
        echo "PHB110-PAIR-$expected"
        trap - EXIT
        poweroff -f ;;
esac
"$lib/voice/prepare" --check
"$lib/voice/prepare"
test -d "$state"
test -f /run/salami-voice-ready
if [ "$expected" = COMBINED ]; then test ! -e /var/lib/salami-voice/pending; fi
sha256sum -c "$lib/voice/mounted.sha256"
dir=/usr/lib/modules/$(uname -r)/kernel/sound
for f in soundcore core/snd core/snd-timer core/snd-pcm core/snd-pcm-dmaengine core/snd-compress soc/snd-soc-core; do
    insmod "$dir/$f.ko"
done
for f in snd-q6dsp-common snd-q6apm q6prm q6prm-clocks q6apm-lpass-dais q6apm-dai; do
    insmod "$dir/soc/qcom/qdsp6/$f.ko"
done
if insmod "$lib/voice-uplink/format.ko" rate=8000; then exit 1; fi
dmesg | grep -q 'salami-voice-format: unsupported board'
test ! -e /sys/module/salami_voice_format
echo PHB110-PAIRED-MODULES-OK
if [ "$expected" = COMBINED ] && [ ! -e /etc/test-write ]; then
    # Exit without confirmation once. No pending state should reach the old kernel.
    test -d "$state"
    echo PHB110-PENDING-IN-RAM
else
    "$lib/voice/prepare" --confirm
    test ! -e "$state"
    echo PHB110-CONFIRMED
fi
echo ok >/etc/test-write
sync
echo "PHB110-PAIR-$expected"
trap - EXIT
poweroff -f
""".replace("@OLD@", ORIGINAL).replace("@GADGET@", lab["GADGET_CHECK"]).replace("@ROLLBACK@", ROLLBACK)


def checked_payload(pkg, tmp, name):
    v.run("sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS", cwd=pkg)
    boot = (pkg / "guard-trial/boot.img").read_bytes()
    size, rd = struct.unpack_from("<II", boot, 8)
    assert len(boot) == 201326592 and boot[:8] == b"ANDROID!" and not rd
    assert struct.unpack_from("<I", boot, 40)[0] == 4
    image = boot[4096:4096+size]
    dtb = (pkg / "salami.dtb").read_bytes()
    assert image == (pkg / "guard-trial/Image").read_bytes() and image.endswith(dtb)
    kernel, cpio = v.extract_image(image[:-len(dtb)], tmp, name)
    assert cpio == (pkg / "guard.cpio").read_bytes()
    assert v.archive_member(cpio, "bin/userdata-root") == (pkg / "guard-handoff").read_bytes()
    assert v.archive_member(cpio, "init") == (HERE.parent / "initramfs/ufs-trial-init.sh").read_bytes()
    for f in lab["paths"]:
        assert v.archive_member(cpio, "etc/boot-" + f) == (pkg / "modules" / f).read_bytes()
    print("CHECK", name, v.digest(boot), flush=True)
    return kernel, cpio


def fixture(base, arm, pkg, pairdir, case, tree):
    obj = base / "work/kernel-build"
    modules = tree / lab["drivers"].rsplit("/", 1)[0]
    for folder in ("", "core", "soc", "soc/qcom", "soc/qcom/qdsp6"):
        for src in (obj / "sound" / folder).glob("*.ko"):
            target = modules / src.relative_to(obj)
            target.parent.mkdir(parents=True, exist_ok=True)
            v.run("aarch64-linux-gnu-strip", "--strip-debug", "-o", target, src)
    if case in ("USB", "WRONG_PACKAGE"):
        for deb in sorted(pairdir.glob("*.deb")):
            v.run("dpkg-deb", "-x", deb, tree)
    else:
        shutil.copytree(pkg / "installed", tree, dirs_exist_ok=True)
        v.run("sha256sum", "--strict", "--quiet", "-c", pkg / "installed.sha256", cwd=tree)
    top = "usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin"
    shutil.copyfile(arm / top, tree / top)
    if case == "ARMED":
        (tree / "var/lib/salami-voice/session-rates/armed").mkdir(parents=True)
    elif case == "PENDING":
        (tree / "var/lib/salami-voice/pending").mkdir()
    elif case == "DISABLED":
        (tree / "etc/salami-voice-disabled").touch()
    elif case == "CHANGED":
        (tree / "usr/lib/salami/voice-uplink/monitor.py").write_text("# changed\n")
    elif case == "STOCK":
        (tree / top).write_bytes(b"changed")
    elif case == "ROLLBACK":
        cpio = (pkg / "guard.cpio").read_bytes()
        assert pair["HOOK"] in v.archive_member(cpio, "bin/userdata-root")
        (tree / "etc/voice-hook").write_bytes(pair["HOOK"])
        (tree / "etc/usb-voice.tar").write_bytes(v.archive_member(cpio, "etc/usb-voice.tar"))
        stage = v.archive_member(cpio, "bin/usb-voice-stage")
        (tree / "bin/usb-voice-stage").write_bytes(FAULTS.encode() + stage)
    shutil.copyfile(pkg / "installed.sha256", tree / "etc/installed.sha256")
    shutil.copyfile(pairdir / "runtime.sha256", tree / "etc/runtime.sha256")
    shutil.copyfile(pairdir / "pair", tree / "etc/expected-pair")
    (tree / "etc/expected").write_text(case + "\n")
    (tree / "sbin/init").write_text(INIT)


def test(base, stock, usb, pkg, arm, out, *, extra=False):
    out.mkdir(mode=0o700)
    tools = base / "work/kernel-build/scripts/dtc"
    with tempfile.TemporaryDirectory(dir=out) as name:
        tmp = Path(name)
        kernel, cpio = checked_payload(pkg, tmp, "combined")
        previous, previous_cpio = checked_payload(usb, tmp, "usb")
        busybox = v.archive_member(cpio, "bin/busybox")
        layout = v.archive_member(cpio, "etc/ufs-layout")
        assert layout == v.archive_member(previous_cpio, "etc/ufs-layout")
        assert v.archive_member(cpio, "bin/usb-voice-stage") == (HERE.parent / "initramfs/usb-voice-stage.sh").read_bytes()
        old = (stock / "repaired/Image").read_bytes()
        assert v.digest(old) == "ed492a99184bba1303630941f76e8c025a6671a3562b73b14ecba22bbb6f756e"
        assert old.endswith((usb / "salami.dtb").read_bytes())
        fallback, _ = v.extract_image(old[:-len((usb / "salami.dtb").read_bytes())], tmp, "fallback")
        # The phone selects __dtb_start, not the DTB appended to Image.
        # Prove both copies are identical, then recover the actual property
        # from the boot payload before projecting it onto QEMU's virt board.
        obj = pkg / "kernel-build-upper"
        tree = (pkg / "salami.dtb").read_bytes()
        running = kernel.read_bytes()
        lo, hi = pair["builtin"](running, obj / "System.map", tree)
        original = (obj / "arch/arm64/boot/Image").read_bytes()
        empty = pair["RESERVED"].encode() + b"\0"
        assert original[lo:hi].count(empty) == 1
        offset = original.index(empty, lo, hi)
        tag = running[offset:offset+len(empty)-1].decode("ascii")
        assert tag == (pkg / "combined/pair").read_text().strip()
        assert running[:offset] + empty + running[offset+len(empty):] == original
        try:
            pair["builtin"](original, obj / "System.map", tree)
        except ValueError:
            pass
        else:
            raise AssertionError("an appended-only pair must be rejected")
        assert tag == v.digest((pkg / "kernel.notes").read_bytes()) + " " + v.digest((pkg / "combined/runtime.sha256").read_bytes())
        pair["verify_tree"](tools, usb / "salami.dtb", pkg / "salami.dtb", tag)
        print("CHECK built-in DTB matches appended tree. Appended-only pair rejected.", flush=True)
        # Use virt's CPU, clocks and block devices. Copy only the post-link property.
        virt = tmp / "virt.dtb"
        v.run("qemu-system-aarch64", "-machine", f"virt,dumpdtb={virt}", "-cpu", "cortex-a72",
              "-smp", "2", "-m", "1024", "-nodefaults", "-nic", "none", "-display", "none",
              "-monitor", "none", "-serial", "stdio", "-kernel", kernel, timeout=20)
        tagged = tmp / "tagged.dtb"
        pair["attach"](tools, virt, tagged, tag)

        def boot(label, target, disks, dtb=None, *, marker=None, ok=True):
            text = v.boot(target, disks, out, label, 120, dtb=dtb)
            assert "Oops:" not in text and "WARNING: CPU" not in text and "BUG:" not in text
            assert (marker or "PHB110-PAIR-" + label) in text, text[-500:]
            if not marker:
                assert ("PHB110-PAIRED-MODULES-OK" in text) == (label in ("COMBINED", "AGAIN", "RETURN", "USB"))
            v.verify_maps(disks, out, label, positive=ok)
            print("PASS", label, "write map verified", flush=True)
            return text

        def disks(case, artifact=pkg):
            path = tmp / case
            path.mkdir()
            side = pkg / ("usb" if case in ("USB", "WRONG_PACKAGE") else "combined")
            create = lambda tree: fixture(base, arm, pkg, side, case, tree)
            valid = lab["make_guest"](path, busybox, "GUARD", artifact, customize=create)
            wrong = lab["make_guest"](path, busybox, "GUARD", artifact, wrong=True) if case == "COMBINED" else valid
            return v.prepare_disks(path, layout, valid, wrong, io.StringIO())[:2]

        normal, alt = disks("COMBINED")
        first = v.overlays(tmp, "start", normal)
        text = boot("COMBINED", kernel, first, tagged)
        assert "USB voice pair active" in text and "PHB110-PENDING-IN-RAM" in text
        assert "PHB110-GADGET-RETRY-PASS" in text and text.count("primary+backup matched disk-ro=1") == 6
        text = boot("RETURN", fallback, first)
        assert "PHB110-CONFIRMED" in text
        text = boot("AGAIN", kernel, first, tagged, marker="PHB110-PAIR-COMBINED")
        assert "PHB110-CONFIRMED" in text and "PHB110-PAIRED-MODULES-OK" in text
        core, _ = disks("USB", usb)
        boot("USB", previous, v.overlays(tmp, "usb", core))
        if not extra:
            return
        available, _ = disks("ROLLBACK")
        result = boot("ROLLBACK", kernel, v.overlays(tmp, "rollback", available), tagged)
        assert result.count("PHB110-FAULT-") == 11
        for case in ("MISSING", "KERNEL", "MANIFEST", "ARMED", "PENDING", "DISABLED", "CHANGED", "STOCK", "WRONG_PACKAGE"):
            available, _ = disks(case)
            dtb = tagged
            if case == "MISSING":
                dtb = None
            elif case in ("KERNEL", "MANIFEST"):
                dtb = tmp / (case + ".dtb")
                bad = ORIGINAL + tag[64:] if case == "KERNEL" else tag[:65] + "0" * 64
                pair["attach"](tools, virt, dtb, bad)
            result = boot(case, kernel, v.overlays(tmp, case, available), dtb)
            assert "USB voice skipped" in result
        for case, reason in (("wrong-gpt", "REJECT LUN 5 GPT mismatch"),
                             ("wrong-root", "REJECT MM boot inputs or installed Iris v3")):
            lun, other = alt[case]
            boot(case, kernel, v.overlays(tmp, case, {**normal, lun: other}), tagged, marker=reason, ok=False)
        for case in ("init-dir", "init-empty"):
            bad = lab["make_guest"](tmp, busybox, "GUARD", pkg, invalid_init=case)
            broken, _, _ = v.prepare_disks(bad.parent, layout, bad, bad, io.StringIO())
            boot(case, kernel, v.overlays(tmp, case, broken), tagged, marker="REJECT userdata root marker", ok=False)


if __name__ == "__main__":
    os.umask(0o077)
    if not __debug__ or len(sys.argv) not in (7, 8):
        sys.exit("Usage: test-phb110-usb-voice.py BASE REPAIRED USB COMBINED ARM64_ROOT NEW_OUTPUT [--extra]")
    test(*(Path(p).resolve() for p in sys.argv[1:7]), extra=sys.argv[7:] == ["--extra"])
