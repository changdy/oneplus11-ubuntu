#!/usr/bin/env python3
"""Load the installed voice package on a synthetic root, then boot the fallback."""
import io
import os
from pathlib import Path
import shutil
import sys
import tarfile
import tempfile

import phb110_qemu as v


GUEST = """#!/bin/sh
export PATH=/bin
/bin/busybox --install -s /bin
trap 'echo UFS-QEMU FAIL; /bin/busybox poweroff -f' EXIT
set -eu
cd /
lib=/usr/lib/salami/voice
dir=/usr/lib/modules/$(uname -r)/kernel/sound
once=/var/lib/salami-voice/session-once
for next in session-next session-rates session-mode; do
    [ -d "/var/lib/salami-voice/$next" ] || break
    test "$(cat "$once/retained")" = original
    test ! -e "$once/armed"
    once=/var/lib/salami-voice/$next
done
if [ -d /var/lib/salami-voice/pending ]; then
    if "$lib/prepare"; then exit 1; fi
    test ! -e /run/salami-voice-ready
    sha256sum -c "$lib/stock.sha256"
    echo PHB110-VOICE-FALLBACK
else
    if [ -d "$once" ]; then
        /bin/sh "$once/try-once"
        test ! -e "$once/armed"
        if [ -e /run/salami-voice-session-once ]; then
            sha256sum -c "$once/handoff.sha256"
        else
            sha256sum -c "$once/base.sha256"
        fi
    fi
    "$lib/prepare" --check
    "$lib/prepare"
    test -f /run/salami-voice-ready
    test -d /var/lib/salami-voice/pending
    sha256sum -c "$lib/mounted.sha256"
    if [ -e /run/salami-voice-session-once ]; then
        # Simulate successful discovery. The next boot must load the installed package.
        "$lib/prepare" --confirm
        test ! -e /var/lib/salami-voice/pending
        echo PHB110-VOICE-ONCE
    else
        echo PHB110-VOICE-PREPARED
    fi
fi
for f in soundcore core/snd core/snd-timer core/snd-pcm core/snd-pcm-dmaengine core/snd-compress soc/snd-soc-core; do
    insmod "$dir/$f.ko"
done
for f in snd-q6dsp-common snd-q6apm q6prm q6prm-clocks q6apm-lpass-dais q6apm-dai; do
    insmod "$dir/soc/qcom/qdsp6/$f.ko"
done
echo PHB110-VOICE-MODULES-OK
if [ -e /uplink.sha256 ]; then
    sha256sum -c /uplink.sha256
    test -f /usr/lib/systemd/system/salami-voice-router.service.d/20-handoff.conf
    test -f /usr/lib/systemd/system/salami-voice-router.service.d/30-uplink.conf
    echo PHB110-VOICE-UPLINK-PACKAGE-OK
fi
if [ -f /rates.ko ] && [ -e /run/salami-voice-session-once ]; then
    insmod /rates.ko
    dmesg | grep -q 'PHB110-ASOC-RATES old=0 new=0x80 stereo=48000'
    echo PHB110-VOICE-RATES-OK
    if [ -f /snd-aloop.ko ]; then
        insmod /snd-aloop.ko pcm_substreams=1
        ALSA_CONFIG_PATH=/synthetic.conf /usr/bin/python3.14 -IBu /loop.py
    fi
fi
if [ -f /format.ko ]; then
    if insmod /format.ko rate=8000; then exit 1; fi
    dmesg | grep -q 'salami-voice-format: unsupported board'
    test ! -e /sys/module/salami_voice_format
    echo PHB110-VOICE-FORMAT-REFUSED
fi
if [ -f /status.ko ]; then
    if insmod /status.ko; then exit 1; fi
    dmesg | grep -q 'salami-voice-status: unsupported board'
    test ! -e /sys/module/salami_voice_status
    echo PHB110-VOICE-STATUS-REFUSED
fi
sync
trap - EXIT
poweroff -f
"""


def install_loop(root, arm, obj):
    here = Path(__file__).resolve().parent
    v.run("aarch64-linux-gnu-strip", "--strip-debug", "-o", root / "snd-aloop.ko",
          obj / "sound/drivers/snd-aloop.ko")
    shutil.copyfile(here / "test-phb110-voice-loop.py", root / "loop.py")
    shutil.copyfile(here / "phb110-uplink-tones.py", root / "tones.py")
    (root / "synthetic.conf").write_text(
        'pcm.hw { @args [ CARD DEV ] @args.CARD { type integer } @args.DEV { type integer } '
        'type hw card $CARD device $DEV }\n')
    (root / "usr/bin").mkdir(exist_ok=True)
    (root / "lib").symlink_to("usr/lib")
    shutil.copyfile(arm / "usr/bin/python3.14", root / "usr/bin/python3.14")
    (root / "usr/bin/python3.14").chmod(0o755)
    shutil.copytree(arm / "usr/lib/python3.14", root / "usr/lib/python3.14",
                    ignore=shutil.ignore_patterns("__pycache__", "test", "tests", "sitecustomize.py"))
    libs = Path("usr/lib/aarch64-linux-gnu")
    (root / libs).mkdir()
    for name in ("ld-linux-aarch64.so.1", "libm.so.6", "libc.so.6", "libz.so.1", "libexpat.so.1",
                 "libffi.so.8", "libcrypto.so.3", "libasound.so.2", "libbz2.so.1", "liblzma.so.5",
                 "libzstd.so.1"):
        shutil.copyfile(arm / libs / name, root / libs / name)
    shutil.copyfile(arm / libs / "ld-linux-aarch64.so.1", root / "usr/lib/ld-linux-aarch64.so.1")
    (root / "usr/lib/ld-linux-aarch64.so.1").chmod(0o755)


UNPAIRED = """#!/bin/sh
export PATH=/bin
/bin/busybox --install -s /bin
trap 'echo UFS-QEMU FAIL; /bin/busybox poweroff -f' EXIT
set -eu
cd /
lib=/usr/lib/salami/voice
sha256sum -c "$lib/files.sha256" >/dev/null
grep -v '  sys/kernel/notes$' "$lib/stock.sha256" >/run/stock-files
sha256sum -c /run/stock-files >/dev/null
grep '  sys/kernel/notes$' "$lib/stock.sha256" >/run/expected-notes
sha256sum -c /etc/actual-notes
if sha256sum -c /run/expected-notes; then exit 1; fi
for opt in --check ''; do
    if sh -x "$lib/prepare" $opt 2>/run/trace; then exit 1; fi
    test "$(grep '^+ ' /run/trace | tail -n 1)" = "+ sha256sum -c $lib/stock.sha256"
    test ! -e /var/lib/salami-voice/pending
    test ! -e /run/salami-voice-ready
    sha256sum -c /run/stock-files >/dev/null
done
echo PHB110-VOICE-UNPAIRED
trap - EXIT
poweroff -f
"""


def test(base, repaired, deb, arm, out, handoff=None, trial=None, *, unpaired=False):
    out.mkdir(mode=0o700)
    if unpaired:
        v.run("sha256sum", "--quiet", "--strict", "-c", "SHA256SUMS", cwd=repaired)
        payload = (repaired / "guard-trial/Image").read_bytes()
        notes = v.digest((repaired / "kernel.notes").read_bytes())
    else:
        payload = (repaired / "repaired/Image").read_bytes()
        v.need(v.digest(payload) == "ed492a99184bba1303630941f76e8c025a6671a3562b73b14ecba22bbb6f756e",
               "wrong kernel")
    obj = base / "work/kernel-build"
    dtb = (obj / "arch/arm64/boot/dts/qcom/sm8550-oneplus-salami.dtb").read_bytes()
    v.need(payload.endswith(dtb), "unexpected device tree")
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        scratch = Path(tmp)
        kernel, cpio = v.extract_image(payload[:-len(dtb)], scratch, "voice")
        layout = v.archive_member(cpio, "etc/ufs-layout")
        root = scratch / "root"
        shutil.copytree(Path(__file__).resolve().parents[2] / "config/phb110-iris-v3", root)
        (root / "SHA256SUMS").rename(root / "usr/local/lib/salami-iris-boot/SHA256SUMS")
        for name in ("bin", "dev", "proc", "run", "sbin", "sys"):
            (root / name).mkdir()
        (root / "bin/busybox").write_bytes(v.archive_member(cpio, "bin/busybox"))
        (root / "bin/busybox").chmod(0o755)
        (root / "bin/sh").symlink_to("busybox")
        (root / "etc/salami-userdata-build").write_bytes(v.BUILD_ID)
        wants = root / "etc/systemd/system/sysinit.target.wants"
        wants.mkdir()
        (wants / "salami-iris-boot.service").symlink_to("../salami-iris-boot.service")
        modules = root / "usr/lib/modules/7.3.5-salami-phosh-adsp-rpmh-trial/kernel"
        for name in ("gpu/drm/msm/msm.ko", "media/platform/qcom/iris/qcom-iris.ko"):
            path = modules / "drivers" / name
            path.parent.mkdir(parents=True)
            shutil.copyfile(v.BUILD / "regression-20261212/pair-mdss-1/reference" / path.name, path)
        sound = obj / "sound"
        for folder in ("", "core", "soc", "soc/qcom", "soc/qcom/qdsp6"):
            for src in (sound / folder).glob("*.ko"):
                dest = modules / src.relative_to(obj)
                dest.parent.mkdir(parents=True, exist_ok=True)
                v.run("aarch64-linux-gnu-strip", "--strip-debug", "-o", dest, src)
        v.run("dpkg-deb", "-x", deb, root)
        uplink = os.environ.get("SALAMI_QEMU_VOICE_UPLINK")
        if uplink:
            v.need(handoff is not None, "uplink needs installed handoff")
            v.run("dpkg-deb", "-x", uplink, root)
            shutil.copyfile(Path(uplink).parent / "installed.sha256", root / "uplink.sha256")
        diagnostic = os.environ.get("SALAMI_QEMU_VOICE_STATUS")
        tx_format = os.environ.get("SALAMI_QEMU_VOICE_FORMAT")
        if tx_format:
            shutil.copyfile(tx_format, root / "format.ko")
        rates = os.environ.get("SALAMI_QEMU_VOICE_RATES")
        loop = os.environ.get("SALAMI_QEMU_VOICE_LOOP") == "1"
        if loop:
            v.need(bool(rates), "loopback requires PCM 3 rate fixture")
            install_loop(root, arm, obj)
        if rates:
            v.need(trial is not None, "rate check requires PCM 3 trial")
            shutil.copyfile(rates, root / "rates.ko")
        if diagnostic:
            shutil.copyfile(diagnostic, root / "status.ko")
        cases = ("PREPARED", "FALLBACK")
        if trial:
            v.run("dpkg-deb", "-x", handoff, root)
            parent = root / "var/lib/salami-voice"
            with tarfile.open(trial, "r:gz") as archive:
                slots = ("session-once", "session-next", "session-rates", "session-mode")
                slot, = [s for s in slots if s in archive.getnames()]
                config = archive.extractfile("90-session-once.conf").read().decode()
                v.need(config.splitlines() == ["[Service]", f"ExecStartPre=/bin/sh /var/lib/salami-voice/{slot}/try-once"],
                       "unexpected voice trial service override")
            v.run("tar", "-xzf", trial, "-C", parent, slot)
            for old in slots[:slots.index(slot)]:
                (parent / old).mkdir()
                (parent / old / "retained").write_text("original")
            (parent / slot / "armed").mkdir()
            cases = ("ONCE", *cases)
        top = "usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin"
        shutil.copyfile(arm / top, root / top)
        if unpaired:
            (root / "etc/actual-notes").write_text(f"{notes}  sys/kernel/notes\n")
            cases = ("UNPAIRED",)
        (root / "sbin/init").write_text(UNPAIRED if unpaired else GUEST)
        (root / "sbin/init").chmod(0o755)
        fs = scratch / "root.ext4"
        with fs.open("xb") as f:
            f.truncate(96 * 1024**2)
        v.run("mke2fs", "-q", "-F", "-t", "ext4", "-b", "4096", "-d", root, fs)
        disks, _, _ = v.prepare_disks(scratch, layout, fs, fs, io.StringIO())
        images = v.overlays(scratch, "voice", disks)
        for case in cases:
            serial = v.boot(kernel, images, out, case, 100)
            if unpaired:
                v.need("PHB110-VOICE-UNPAIRED" in serial and "Oops:" not in serial
                       and "WARNING: CPU" not in serial, "unpaired voice package was not rejected as expected")
                v.verify_maps(images, out, case, positive=True)
                print("PASS: unpaired kernel refused before any voice mounts or pending marker", flush=True)
                continue
            v.need("PHB110-VOICE-" + case in serial and "PHB110-VOICE-MODULES-OK" in serial
                   and "Oops:" not in serial and "WARNING: CPU" not in serial, "voice check failed")
            if uplink:
                v.need("PHB110-VOICE-UPLINK-PACKAGE-OK" in serial, "uplink files or overrides missing")
                print("PASS:", case, "installed base, handoff and uplink coexist")
            if tx_format:
                v.need("PHB110-VOICE-FORMAT-REFUSED" in serial, "format board check failed")
                print("PASS:", case, "TX format trial rejected on QEMU virt")
            if diagnostic:
                v.need("PHB110-VOICE-STATUS-REFUSED" in serial, "board check failed")
                print("PASS:", case, "diagnostic rejected on QEMU virt")
            if rates and case == "ONCE":
                v.need("PHB110-VOICE-RATES-OK" in serial, "rate mask regression")
                print("PASS:", case, "ASoC rate mask 0 to 0x80, 48000 stereo")
                if loop:
                    v.need("PHB110-VOICE-LOOP-OK" in serial, "missing PCM loopback")
                    print("PASS:", case, "ARM64 kernel loopback, exact tones and gaps")
            v.verify_maps(images, out, case, positive=True)
            print("PASS:", case, "drivers loaded and write map checked", flush=True)


if __name__ == "__main__":
    unpaired = sys.argv[1:2] == ["--reject-unpaired"]
    args = sys.argv[2:] if unpaired else sys.argv[1:]
    if len(args) not in ((5,) if unpaired else (5, 7)):
        raise SystemExit("Usage: test-phb110-voice-boot.py [--reject-unpaired] BASE BUILD DEB ARM64_ROOT NEW_DIR "
                         "[INSTALLED_HANDOFF_DEB TRIAL_TAR_GZ]")
    test(*(Path(p).resolve() for p in args), unpaired=unpaired)
