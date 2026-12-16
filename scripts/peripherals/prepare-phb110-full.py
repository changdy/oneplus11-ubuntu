#!/usr/bin/env python3
"""Join the verified lab F display handoff to the guarded USB/voice boot."""
from pathlib import Path
import io
import runpy
import sys
import tarfile

HERE = Path(__file__).resolve().parents[1]
voice = runpy.run_path(str(HERE / "peripherals/phb110-voice-pair.py"))
mm = runpy.run_path(str(HERE / "prepare-salami-mm-boot.py"))
lab = runpy.run_path(str(HERE / "prepare-phb110-lab.py"))
cpio = runpy.run_path(str(HERE / "phb110-initramfs.py"))
once, sha, check = mm["once"], mm["sha"], voice["check"]
RELEASE = "7.3.5-salami-phosh-adsp-rpmh-trial"


def bundle(root):
    # Sort entries and omit host ownership, timestamps and build paths.
    data = {"modules/" + name: body for name, body in voice["files"](root).items()}
    data["module.sha256"] = voice["manifest"](data)
    stream = io.BytesIO()
    with tarfile.open(fileobj=stream, mode="w", format=tarfile.GNU_FORMAT) as tar:
        for name, body in sorted(data.items()):
            member = tarfile.TarInfo(name)
            member.mode = 0o644
            member.size = len(body)
            tar.addfile(member, io.BytesIO(body))
    return stream.getvalue()


def prepare(base, usb, inputs, installed, out, mods, *, irq_trial=None):
    root = mods / "root/lib/modules" / RELEASE
    msm, iris = lab["PAIRS"]["F"][0], mm["IRIS"]
    check(root / "kernel/drivers/gpu/drm/msm/msm.ko", msm)
    check(root / "kernel/drivers/media/platform/qcom/iris/qcom-iris.ko", iris)
    for line in (inputs / "base/package/usr/lib/salami/voice/stock.sha256").read_text().splitlines():
        digest, name = line.split()
        prefix = f"usr/lib/modules/{RELEASE}/"
        if name.startswith(prefix):
            check(root / name.removeprefix(prefix), digest)
    config = usb / "guard-trial/kernel.config"
    v3 = HERE.parent / "config/phb110-iris-v3"
    original = mm["render"](v3, usb / "modules", config)
    check(usb / "guard-handoff", sha(original))
    script = mm["render_pair"](v3, out / "modules", config, msm).decode()
    payload = bundle(root)
    hook = (HERE / "initramfs/full-modules.sh.in").read_text()
    hook = once(hook, "__ARCHIVE__", sha(payload))
    hook = once(hook, "__INDEX__", sha((root / "modules.dep.bin").read_bytes()))
    script = once(script, "mm_originals && mm_prepare ||", hook + "mm_originals && mm_prepare && full_prepare ||")
    script = once(script, "if mm_originals &&", "if mm_originals && full_bind &&")
    extra = [(b"etc/full-modules.tar", payload)]
    if irq_trial:
        mode = {"--irq-watch": "watch", "--irq-split": "split"}[irq_trial]
        extra.append((b"bin/phb110-irq", (HERE / "initramfs/phb110-irq.sh").read_bytes()))
        # GPT, paired modules and the read-only root have all been checked.
        # This experiment must never gate switching to the installed root.
        anchor = "umount /newroot\nenable_userdata\n"
        script = once(script, anchor, f'''if [ "$board" = salami ]; then
    if /bin/sh /bin/phb110-irq {mode} >> /run/evidence/report.txt 2>&1; then
        report "IRQ trial {mode} verified"
    else
        report "IRQ trial {mode} skipped or failed, check report"
    fi
fi
''' + anchor)
    staging = out / "full-guard"
    staging.mkdir()
    (staging / "guard-handoff").write_bytes(script.encode())
    data = cpio["compose"]((base / "stock.cpio").read_bytes(), out / "modules",
                           script.encode(), gadget=(usb / "usb-gadget").read_bytes())
    (staging / "guard.cpio").write_bytes(data)
    voice["stage"](staging, inputs, installed, out, extra_files=extra)


if __name__ == "__main__":
    prepare(*map(Path, sys.argv[1:7]), irq_trial=sys.argv[7] if len(sys.argv) == 8 else None)
