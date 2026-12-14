"""Check both packaged kernels and run the phone-matched systemd generator under ARM64 emulation."""
import hashlib
import os
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory

here = Path(__file__).resolve().parent
pack = here.parent / "rpmh-boot-pack-20261212"
original = pack / "guard-bcm-a-artifacts"
control = pack / "guard-bcm-nocontainer-artifacts"
root = Path("/opt/salami-build/phosh-mdss-handoff-20261210T011937Z/work/rootfs")
generator = root / "usr/lib/systemd/system-generators/systemd-debug-generator"
shared = root / "usr/lib/aarch64-linux-gnu/systemd/libsystemd-shared-259.so"
units = ["docker.socket", "docker.service", "containerd.service"]


def check(condition, message):
    if not condition:
        raise RuntimeError(message)


def sha(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def inspect(path):
    run(["sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS"], check=True, cwd=path)
    boot_digest = sha(path / "boot-userdata.img")
    print(path.name, boot_digest)
    cmd = (path / "candidate-cmdline.txt").read_text().strip()
    cfg = (path / "kernel.config").read_text().splitlines()
    check("CONFIG_CMDLINE_FORCE=y" in cfg and f'CONFIG_CMDLINE="{cmd}"' in cfg, "effective CONFIG_CMDLINE")
    qemu = here.parent / "ufs-installed-qemu-20261212" / (path.name.removesuffix("-artifacts") + "-qemu")
    check("boot-userdata.img sha256=" + boot_digest in (qemu / "inputs.txt").read_text(), "QEMU input digest")
    summary = (qemu / "summary.txt").read_text()
    for tag in ["valid-root", "cold-reboot", "wrong-root", "wrong-gpt"]:
        check("PASS " + tag + ":" in summary, tag)
    return cmd, [line for line in cfg if not line.startswith("CONFIG_CMDLINE=")]


def simulate(cmd, masks):
    with TemporaryDirectory() as tmp:
        base = Path(tmp)
        dirs = [base / name for name in ("normal", "early", "late")]
        for directory in dirs:
            directory.mkdir()
        run(["qemu-aarch64-static", "-L", root, "-E", "SYSTEMD_PROC_CMDLINE=" + cmd,
             "-E", "SYSTEMD_IN_INITRD=0", generator, *dirs], check=True, timeout=10)
        actual = {str(p.relative_to(base)): os.readlink(p) for p in base.rglob("*") if p.is_symlink()}
        check(actual == {"early/" + name: "/dev/null" for name in masks}, str(actual))
        print("PASS generated masks", actual)


check(sha(generator) == "50a7370ca302b0977312ccbc5d491962ea1ff1352be02fccf7d3ad646385ce2b", "generator differs")
check(sha(shared) == "cc9d84c0d52e9a2fb62fa9e19c91373a398fc4d55ccb32d562f54c681eb93795", "library differs")
cmd_a, cfg_a = inspect(original)
cmd_b, cfg_b = inspect(control)
check(cfg_a == cfg_b, "Kconfig mismatch")
check(cmd_b == cmd_a + "".join(" systemd.mask=" + name for name in units), "cmdline mismatch")
for item in ("candidate-full-source.patch", "salami.dtb", "Module.symvers", "initramfs.sha256",
             "rebuilt-baseline.sha256", "extra.sha256"):
    check(sha(original / item) == sha(control / item), "difference in " + item)
print("PASS same source, DTB, module symbols, initramfs, baseline and Kconfig except the three masks")
simulate(cmd_a, [])
simulate(cmd_b, units)
simulate(cmd_a, [])
