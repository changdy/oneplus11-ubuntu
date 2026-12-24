#!/usr/bin/env python3
"""Explicit PHB110 userspace upgrade. Never write a partition or start the early worker."""
import argparse
import fcntl
import hashlib
import io
import os
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import tarfile
import tempfile

HERE = Path(__file__).resolve().parent
HALL = Path("/usr/lib/salami/hall-slider")
PACKAGES = ("libssc2", "iio-sensor-proxy", "salami-hall-slider")
UNITS = ("salami-hall-slider.service", "salami-ssc-display.service")
READY = Path("/run/salami-ssc-display.ready")


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def output(*cmd):
    return subprocess.check_output(cmd, text=True).strip()


def verify_files(root, manifest):
    subprocess.run(["sha256sum", "--strict", "--quiet", "-c", manifest], cwd=root, check=True)


def payload(package):
    archive = subprocess.check_output(["dpkg-deb", "--fsys-tarfile", package])
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        return {Path("/") / item.name: tar.extractfile(item).read()
                for item in tar if item.isfile()}


def verify_bundle(root):
    verify_files(root, "RELEASE.sha256")
    files = {p.relative_to(root).as_posix() for p in root.rglob("*") if p.is_file()}
    require(not any(p.is_symlink() for p in root.rglob("*")), "Unexpected symlink in release")
    listed = [line[66:] for line in (root / "RELEASE.sha256").read_text().splitlines()]
    require(len(listed) == len(set(listed)) and set(listed) == files - {"RELEASE.sha256"},
            "Unexpected or duplicate release files")
    verify_files(root, "SHA256SUMS")
    for helper in ("salami-ssc-direct", "stage-salami-ssc-live.py", "stock-table.py",
                   "stage-salami-ssc-config.py", "ssccli", "libssc.so.2", "run-salami-light.sh",
                   "run-salami-ssc-once.py", "run-salami-ssc-once.sh", "check-salami-light.py"):
        require((root / "bin" / helper).is_file(), f"Missing SSC helper {helper}")
    packages = [root / "packages" / (pkg + ".deb") for pkg in PACKAGES]
    inventory = []
    for name, path in zip(PACKAGES, packages):
        require(output("dpkg-deb", "-f", path, "Package") == name and
                output("dpkg-deb", "-f", path, "Architecture") == "arm64", "Wrong package")
        inventory.append(f"{name}\t{output('dpkg-deb', '-f', path, 'Version')}\tarm64")
    require(sorted(inventory) == (root / "packages.tsv").read_text().splitlines(),
            "Package versions do not match release manifest")
    hall = payload(packages[2])
    for name in ("boards", "match-phb110-board.sh"):
        require(hall.get(HALL / name) == (root / "bin" / name).read_bytes(),
                "Wrong Hall/SSC kernel pairing")
    for name in ("mxm1120-slider.ko", "salami-hall-identify.ko", "salami_hall_runtime_overlay.ko"):
        require(HALL / name in hall, f"Missing {name}")
    system = Path("/usr/lib/systemd/system")
    condition = hall.get(system / "salami-hall-slider.service.d/installed.conf", b"")
    require(b"ExecCondition=/bin/bash /usr/lib/salami/hall-slider/match-phb110-board.sh"
            in condition.splitlines(), "Missing Hall kernel check")
    for unit in ("salami-ssc-display.service", "iio-sensor-proxy.service.d/90-salami-ssc-display.conf"):
        require(hall.get(system / unit) == (root / "bin" / Path(unit).name).read_bytes(),
                f"Missing or mismatched {unit}")
    proxy = payload(packages[1])
    defaults = proxy.get(Path("/usr/share/glib-2.0/schemas/91-salami-display.gschema.override"), b"")
    require(b"ambient-enabled=true" in defaults.splitlines() and
            b"orientation-lock=false" in defaults.splitlines() and
            Path("/usr/lib/udev/rules.d/81-salami-ssc-accelerometer.rules") in proxy,
            "Missing Phosh display defaults or accelerometer rule")
    rows = [line.split() for line in (root / "bin/boards").read_text().splitlines()]
    require([row[0] for row in rows] == ["split1", "k2"], "Missing release or fallback")
    for name, notes, pair, boot, size, edges, block, page in rows:
        require(all(re.fullmatch("[a-f0-9]{64}", v) for v in (notes, pair, boot, edges, page))
                and size == "393216" and 0 < int(block) < int(size)//8, "Malformed profile")
    for index in (1, 3, 7):
        require(rows[0][index] != rows[1][index], "Ambiguous release profiles")
    return packages, rows


def identify(ssc, rows):
    notes = hashlib.sha256(Path("/sys/kernel/notes").read_bytes()).hexdigest()
    matches = [r for r in rows if r[1] == notes]
    require(len(matches) == 1, "Unsupported kernel. Rebuild the whole PHB110 release")
    name, _, pair, boot, size, edges, block, page = matches[0]
    ssc["verify_board"](notes, pair)
    require(ssc["adsp_running"](), "ADSP unavailable")
    device = ssc["boot_device"]()
    require(ssc["boot_edges"](device) == f"{size} {edges}", "Wrong boot_a size or edges")
    with device.open("rb", buffering=0) as stream:
        stream.seek(int(block)*4096)
        require(hashlib.sha256(stream.read(4096)).hexdigest() == page, "Wrong boot_a kernel page")
    print(f"PHB110 {name} kernel, device tree, firmware and module matched", flush=True)
    return device, boot


def verify_installed(packages, display):
    for name, path in zip(PACKAGES, packages):
        status = output("dpkg-query", "-W", "-f=${Status} ${Version}", name)
        require(status == "install ok installed " + output("dpkg-deb", "-f", path, "Version"),
                f"Package missing or mismatched: {name}")
    require(not output("dpkg", "--verify", *PACKAGES), "Installed package files differ")
    verify_files(HALL, "SHA256SUMS")
    verify_files(display, "early.sha256")
    require((display / "bin/run-salami-ssc-once.sh").read_bytes() ==
            (HERE / "bin/run-salami-ssc-once.sh").read_bytes(), "Stale SSC launcher")
    for filename in ("boards", "match-phb110-board.sh"):
        expected = (HERE / "bin" / filename).read_bytes()
        require(expected == (HALL / filename).read_bytes() == (display / "bin" / filename).read_bytes(),
                "Mixed Hall and SSC profiles")
    subprocess.run(["/bin/bash", HALL / "match-phb110-board.sh"], check=True)
    for unit in UNITS:
        require(output("systemctl", "is-enabled", unit) == "enabled", f"Disabled {unit}")


def check_runtime(packages, display):
    verify_installed(packages, display)
    for unit in (UNITS[0], "iio-sensor-proxy.service"):
        require(output("systemctl", "is-active", unit) == "active", f"Inactive {unit}")
    require(Path("/dev/input/salami-alert-slider").is_char_device(), "Missing slider input")
    require(READY.is_file() and output("systemctl", "show", UNITS[1], "-p", "Result", "--value")
            == "success", "SSC early boot incomplete")
    require(any(len(t) >= 4 and t[0] == "400" and t[3] == "5" for t in
                (line.split() for line in output("timeout", "4", "qrtr-lookup", "400").splitlines())),
            "No SSC service on node 5")
    for prop in ("HasAmbientLight", "HasAccelerometer"):
        require(output("busctl", "--system", "get-property", "net.hadess.SensorProxy",
                       "/net/hadess/SensorProxy", "net.hadess.SensorProxy", prop) == "b true",
                f"Proxy missing {prop}")
    print("PASS slider, SSC, ambient light and accelerometer available. Physical tests still required.")


def check_upgrade(ssc, packages):
    display = ssc["DISPLAY"]
    require(not (ssc["ROOT"] / "armed").exists(), "One-shot trial is armed")
    require(display.resolve() == display and not display.is_symlink(), "Unexpected SSC path")
    if display.exists():
        require((display / "bin/boards").is_file() and display.stat().st_uid == 0
                and display.stat().st_mode & 0o077 == 0, "Unmanaged SSC snapshot")
    for f in ("salami-ssc-display.service", "iio-sensor-proxy.service.d/90-salami-ssc-display.conf"):
        require(not os.path.lexists(Path("/etc/systemd/system") / f), "Conflicting manual SSC setup")
    subprocess.run(["dpkg", "--no-act", "--install", *packages], check=True)


def install(ssc, packages, device, boot):
    check_upgrade(ssc, packages)
    display = ssc["DISPLAY"]
    dt = ssc["DT"]
    files = (dt / "model", dt / "chosen/fdt-handoff/stock-bootargs",
             Path("/etc/salami-userdata-build"), ssc["MODULE"],
             ssc["FW"] / "adsp.mdt", ssc["FW"] / "modem.mdt")
    # Never put a raw registry on persistent storage. Keep the previous sealed
    # snapshot locally, including when the package manager needs recovery.
    stage = Path(tempfile.mkdtemp(prefix=".salami-ssc-", dir=display.parent))
    try:
        with tempfile.TemporaryDirectory(dir="/run", prefix="salami-als.") as tmp:
            work = Path(tmp)
            shutil.copytree(HERE / "bin", work / "bin")
            shutil.copyfile(HERE / "SHA256SUMS", work / "SHA256SUMS")
            ssc["display_snapshot"](work, stage / "new", device, files, mobile_boot=boot)
        # All units and the readiness gate must exist before the proxy's
        # postinst triggers udev. Do not manually start the early worker.
        subprocess.run(["dpkg", "--unpack", *packages], check=True)
        subprocess.run(["systemctl", "daemon-reload"], check=True)
        subprocess.run(["dpkg", "--configure", *PACKAGES], check=True)
    except BaseException:
        shutil.rmtree(stage)
        raise
    if display.exists():
        display.rename(stage / "previous")
        print(f"Previous private snapshot retained in {stage}/previous", flush=True)
    try:
        (stage / "new").rename(display)
        subprocess.run(["systemctl", "daemon-reload"], check=True)
        subprocess.run(["systemctl", "enable", *UNITS], check=True)
        verify_installed(packages, display)
    except BaseException:
        if display.exists():
            display.rename(stage / "failed")
        if (stage / "previous").exists():
            (stage / "previous").rename(display)
        raise
    if not (stage / "previous").exists():
        stage.rmdir()
    print("Installed. No reboot requested. Run check after a separately authorized normal reboot.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("verify", "preflight", "install", "check"))
    args = parser.parse_args()
    os.umask(0o077)
    os.environ.update(LC_ALL="C", PATH="/usr/sbin:/usr/bin:/sbin:/bin")
    if args.action != "verify":
        require(os.geteuid() == 0 and HERE.parent == Path("/run") and HERE.name.startswith("salami-als.")
                and HERE.stat().st_uid == 0 and HERE.stat().st_mode & 0o077 == 0
                and output("findmnt", "-no", "FSTYPE", "-T", HERE) == "tmpfs",
                "Use a private root-owned directory under /run/salami-als.*")
    packages, rows = verify_bundle(HERE)
    if args.action == "verify":
        print("PASS PHB110 release contents")
        return
    ssc = runpy.run_path(str(HERE / "bin/run-salami-ssc-once.py"))
    device, boot = identify(ssc, rows)
    if args.action == "install":
        with open("/run/salami-mobile-upgrade.lock", "a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            install(ssc, packages, device, boot)
    else:
        require(ssc["boot_digest"](device) == boot, "Full boot_a digest mismatch")
        if args.action == "check":
            check_runtime(packages, ssc["DISPLAY"])
        else:
            check_upgrade(ssc, packages)
            print("PASS read-only preflight")


if __name__ == "__main__":
    main()
