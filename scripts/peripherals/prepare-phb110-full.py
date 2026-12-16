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


def server_overlay(script, root, out, extras, upper, extra):
    # Drop both the installer and the only path that unlocks the disk. Keep
    # the original GPT, ext4, build marker and MM checks before the overlay.
    source = (HERE / "initramfs/userdata-root.sh").read_text()
    script = once(script, source[source.index("enable_userdata()"):source.index("userdata_ready()")], "")
    archive = (upper / "server.tar").read_bytes()
    build = sha((out / "upper.sha256").read_bytes() + (out / "extras.sha256").read_bytes())[:16]
    (out / "build-id.txt").write_text(f"split1-server-{build}\n")
    hook = (HERE / "initramfs/split-server.sh.in").read_text()
    hook = once(once(hook, "__SERVER_SHA__", sha(archive)), "__BUILD__", build)
    script = once(script, source[source.index("umount /newroot\nenable_userdata"):source.index("for m in dev")], hook)
    forbidden = ("--setrw", "enable_userdata", "install-userdata", "ext4 -o rw")
    voice["need"](not any(s in script for s in forbidden), "writable server trial")
    extra.extend([(b"etc/server.tar", archive),
                  (b"bin/overlay.ko", (root / "kernel/fs/overlayfs/overlay.ko").read_bytes()),
                  (b"bin/salami-trial-reset.ko", (extras / "salami-trial-reset.ko").read_bytes())])
    return script


def server_phy(data, root):
    # The PHY is needed before the full tree can be mounted. Replace the
    # copy in the archived initramfs with this build's stripped module.
    off = 0
    while off < len(data):
        hdr = data[off:off+110]
        voice["need"](hdr.startswith(b"070701"), "invalid newc")
        count, size = int(hdr[94:102], 16), int(hdr[54:62], 16)
        start = (off + 110 + count + 3) & ~3
        end = (start + size + 3) & ~3
        name = data[off+110:off+109+count]
        if name == b"bin/phy-qcom-qmp-ufs.ko":
            cpio["checked"](data[start:start+size], "024794554aec71eaf9eea3609cebd165788455227a7ffbc281d894e4618c0af6")
            phy = (root / "kernel/drivers/phy/qualcomm/phy-qcom-qmp-ufs.ko").read_bytes()
            return data[:off+54] + b"%08x" % len(phy) + data[off+62:start] + cpio["pad"](phy) + data[end:]
        off = end
    raise ValueError("missing UFS PHY")


def prepare(base, usb, inputs, installed, out, mods, *, irq_trial=None, server=()):
    root = mods / "root/lib/modules" / RELEASE
    msm, iris = lab["PAIRS"]["F"][0], mm["IRIS"]
    if server:
        check(mods / "SHA256SUMS", "a2d3519242ec6db69fd81c2ecde19f4d1b4198079844af5ccc350579c5d0ec19")
        msm = "33d830863b0b6ec0a07885f891aa92789c56ff1448b922458f5eae05c658e0fc"
        extras, upper = server
        check(extras / "SHA256SUMS", "93f509269b57d8da6675bbcf8de72dd83daac3d101dd6d6b357495383ba486f2")
        check(upper / "server.tar", "dfd8f75d8198cecc4c1763a7112fd810efe661255ee94357b537223160f6d1be")
        check(extras / "salami-voice-format.ko", sha((inputs / "format/salami-voice-format.ko").read_bytes()))
        for name in ("snd-q6apm", "q6apm-dai", "q6apm-lpass-dais", "q6prm"):
            check(extras / f"voice/{name}.ko", sha((inputs / f"modules/voice/{name}.ko").read_bytes()))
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
    if server:
        voice["need"](irq_trial == "--irq-split" and len(server) == 2, "server trial needs split1")
        script = server_overlay(script, root, out, *server, extra)
    staging.mkdir()
    (staging / "guard-handoff").write_bytes(script.encode())
    data = cpio["compose"]((base / "stock.cpio").read_bytes(), out / "modules",
                           script.encode(), gadget=(usb / "usb-gadget").read_bytes())
    if server:
        data = server_phy(data, root)
    (staging / "guard.cpio").write_bytes(data)
    voice["stage"](staging, inputs, installed, out, extra_files=extra, require_voice=bool(server))


if __name__ == "__main__":
    prepare(*map(Path, sys.argv[1:7]), irq_trial=sys.argv[7] if len(sys.argv) >= 8 else None,
            server=tuple(map(Path, sys.argv[8:])))
