"""Check both trial packages against the deployed kernel package."""

from hashlib import file_digest
from pathlib import Path
import subprocess
import tarfile

work = Path("/opt/salami-build")
package = "linux-image-7.3.5-salami-phosh-adsp-rpmh-trial.deb"
panel = "/drivers/gpu/drm/panel/panel-samsung-amb670yf07-iris7.ko"
base = work / "phosh-hardened-mdss-icc-modclk-20261210" / "work/kernel-package"


def package_members(path):
    with subprocess.Popen(["dpkg-deb", "--fsys-tarfile", path], stdout=subprocess.PIPE) as process:
        with tarfile.open(fileobj=process.stdout, mode="r|") as archive:
            members = {}
            for entry in archive:
                digest = (
                    file_digest(archive.extractfile(entry), "sha256").hexdigest()
                    if entry.isfile()
                    else None
                )
                members[entry.name] = (entry.type, entry.mode, entry.linkname, digest)
        if process.wait():
            raise RuntimeError(f"Could not read {path}")
        return members


baseline = package_members(base / package)
for mode in ("wqhd", "fhd"):
    artifacts = work / f"black-screen-20261210-{mode}"
    variant = package_members(artifacts / package)
    if baseline.keys() != variant.keys():
        raise SystemExit(f"{mode}: package member list changed")
    changed = [name for name in baseline if baseline[name] != variant[name]]
    if len(changed) != 1 or not changed[0].endswith(panel):
        raise SystemExit(f"{mode}: unexpected package changes {changed}")
    module = (artifacts / Path(panel).name).read_bytes()
    marker = f"{mode.upper()}%u initialization complete".encode()
    if marker not in module:
        raise SystemExit(f"{mode}: missing display mode marker")
    print(f"{mode}: compared {len(baseline)} members, only the intended panel module changed")

control = work / "black-screen-20261210-fhd"
handoff = work / "black-screen-20261210-fhd-handoff"
if (handoff / package).exists():
    control_files = package_members(control / package)
    handoff_files = package_members(handoff / package)
    if control_files.keys() != handoff_files.keys():
        raise SystemExit("Iris7 handoff trial: package member list changed")
    changed = [name for name in control_files if control_files[name] != handoff_files[name]]
    if len(changed) != 1 or not changed[0].endswith(panel):
        raise SystemExit(f"Iris7 handoff trial: unexpected package changes {changed}")
    module = (handoff / Path(panel).name).read_bytes()
    if b"using inherited Iris7 ABYP on first prepare" not in module:
        raise SystemExit("Iris7 handoff trial: missing first-prepare marker")
    print(f"Iris7 handoff trial: compared {len(control_files)} FHD members, only the panel module changed")

drive_trial = work / "black-screen-20261210-fhd-phy-drive"
if (drive_trial / package).exists():
    control_files = package_members(control / package)
    drive_files = package_members(drive_trial / package)
    if control_files.keys() != drive_files.keys():
        raise SystemExit("Stock PHY drive trial: package member list changed")
    changed = [name for name in control_files if control_files[name] != drive_files[name]]
    if len(changed) != 1 or not changed[0].endswith("/drivers/gpu/drm/msm/msm.ko"):
        raise SystemExit(f"Stock PHY drive trial: unexpected package changes {changed}")
    module = (drive_trial / "msm.ko").read_bytes()
    if b"using stock TX drive calibration=0x01 strength=0xff" not in module:
        raise SystemExit("Stock PHY drive trial: missing stock TX drive marker")
    if b"Salami DSI0 RX count=" not in module:
        raise SystemExit("Stock PHY drive trial: missing DSI reply trace")
    print(f"Stock PHY drive trial: compared {len(control_files)} FHD members, only msm.ko changed")
