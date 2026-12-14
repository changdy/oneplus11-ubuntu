"""Check the local PHB110 RAM comparison, without accessing the handset."""
import hashlib
import importlib.util
import re
from pathlib import Path

here = Path(__file__).resolve().parent
pair = here / "mm-ram-b-artifacts"
spec = importlib.util.spec_from_file_location("field", here.parent / "coordination-20261211/run-field-kernel.py")
field = importlib.util.module_from_spec(spec)
spec.loader.exec_module(field)

def check(value, explanation):
    if not value:
        raise SystemExit(explanation)

def digest(path):
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()

source = here.parent / "rpmh-stall-fix-20261212/salami-rpmh-mm-stall-guard.patch"
patch = digest(source)
check(patch == digest(here / "mm-ram-b.patch"), "Rebuild after changes to the patch")
check((pair / "extra.sha256").read_text().split() == [patch, "build/rpmh-boot-pack-20261212/mm-ram-b.patch"],
      "Patch differs from the build input")
print("Guard source", patch)
previous = here.parent / "rpmh-ufs-runtime-guard-20261211/artifacts/mode-1"
base = field.checked_manifest(previous)
outputs = []
for mode in ("0", "1"):
    root = pair / ("mode-" + mode)
    manifest = field.checked_manifest(root)
    outputs.append(manifest)
    for name in ("salami.dtb", "msm.ko", "initramfs.sha256", "ufs-layout", "upper-manifest.txt",
                 "build-id.txt", "kernel-release.txt", "trial-return-action.txt", "trial-return-seconds.txt",
                 "trial-reset.txt", "trial-ufs-gating.txt", "trial-ufs-runtime-pm.txt", "trial-ufs-scaling.txt"):
        check(manifest[name] == base[name], f"Changed RAM trial dependency {name}")
    flags = re.findall('^CONFIG_CMDLINE="(.*)"$', (root / "kernel.config").read_text(), re.M)
    expected = re.findall('^CONFIG_CMDLINE="(.*)"$', (previous / "kernel.config").read_text(), re.M)
    check(len(expected) == 1 and flags == [expected[0] + " qcom_rpmh.salami_mm_stall_guard=" + mode],
          "Unexpected command line")
    data = (root / "Image-rpmh-ram").read_bytes()
    check(all(marker in data for marker in (b"Salami MM stall guard enabled", b"Salami MM stall: TCS=",
                                           b"qcom_rpmh.salami_mm_stall_guard\0", flags[0].encode())),
          "Missing guard strings or command line")
    summary = (pair / f"qemu-{mode}-summary.log").read_text(errors="replace")
    for marker in ("SALAMI_FIELD_RAM_OVERLAY_OK", "QEMU verified six GPT pairs",
                   "SALAMI_SYSTEMD_POWER_OFF_TIMER", "reboot: Power down", flags[0]):
        check(marker in summary, f"Missing {marker}")
    print(f"Mode {mode}", manifest["boot-rpmh-ram.img"], "AVB, overlay, poweroff and paired files checked")
check(outputs[0]["boot-rpmh-ram.img"] != outputs[1]["boot-rpmh-ram.img"], "No difference between modes")
print("Offline RAM pair OK")
