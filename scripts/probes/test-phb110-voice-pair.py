#!/usr/bin/env python3
"""Exercise both packaged kernel gates, including the installed fallback, without hardware."""
from pathlib import Path
import os
import runpy
import subprocess
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest.mock import patch

here = Path(__file__).resolve().parent
tools = runpy.run_path(str(here.parent / "peripherals/phb110-voice-pair.py"))
manifest, files = tools["manifest"], tools["files"]
lib = tools["LIB"]
topology = Path("usr/lib/firmware/qcom/sm8550/salamisnd-tplg.bin")


def test(usb, build, installed):
    with TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        gates = {}
        notes = {
            "installed": installed.read_bytes(),
            "usb": (usb / "kernel.notes").read_bytes(),
            "combined": (build / "kernel.notes").read_bytes(),
        }
        assert tools["sha"](notes["installed"]) == tools["OLD_NOTES"]
        assert tools["sha"](notes["usb"]) == tools["USB_NOTES"]
        assert len(set(notes.values())) == len(notes)
        for name in notes:
            if name == "installed":
                root = build / "installed"
                assert manifest(files(root)) == (build / "installed.sha256").read_bytes()
            else:
                root = tmp / name
                folder = build / name
                subprocess.run(["sha256sum", "-c", "--strict", "--quiet", "SHA256SUMS"], cwd=folder, check=True)
                version = "1.0+phb110.20261215+pair1." + tools["sha"](notes[name])[:12]
                for part, (pkg, _) in tools["PACKAGES"].items():
                    deb = folder / (pkg + "_arm64.deb")
                    def field(key):
                        return subprocess.check_output(["dpkg-deb", "-f", deb, key], text=True).strip()
                    assert field("Package") == pkg and field("Version") == version and field("Architecture") == "arm64"
                    if part != "base":
                        assert "salami-voice (= " + version + ")" in field("Depends")
                    if part == "uplink":
                        assert "salami-voice-handoff (= " + version + ")" in field("Depends")
                    subprocess.run(["dpkg-deb", "-x", deb, root], check=True)
                assert manifest(files(root / lib)) == (folder / "runtime.sha256").read_bytes()
                assert (root / lib / "voice-audio").read_bytes() == (root / lib / "voice-handoff/voice-audio").read_bytes()
            subprocess.run(["sha256sum", "-c", "--quiet", "--strict", lib / "voice/files.sha256"], cwd=root, check=True)
            stock = (root / lib / "voice/stock.sha256").read_text().splitlines()
            pinned, = [row.split()[0] for row in stock if row.endswith("  sys/kernel/notes")]
            func = runpy.run_path(str(root / lib / "voice-uplink/uplink.py"))["compatible"]
            gates[name] = (pinned, func)
            print("PASS", name, "voice, handoff and uplink file inventory")

        system = tmp / "system"
        def path(p):
            return system / str(p).lstrip("/")
        model = path("/proc/device-tree/model")
        ready = path("/run/salami-voice-ready")
        kernel = path("/sys/kernel/notes")
        top = path(topology)
        for f in (model, ready, kernel, top):
            f.parent.mkdir(parents=True, exist_ok=True)
        model.write_bytes(b"OnePlus 11 (salami)\0")
        ready.touch()
        top.write_bytes((build / "installed" / lib / "voice/salamisnd-tplg.bin").read_bytes())
        fake_os = SimpleNamespace(uname=lambda: SimpleNamespace(release="7.3.5-salami-phosh-adsp-rpmh-trial"))
        for target, (pinned, func) in gates.items():
            with patch.dict(func.__globals__, Path=path, os=fake_os):
                for running, content in notes.items():
                    kernel.write_bytes(content)
                    assert (tools["sha"](content) == pinned) == (target == running)
                    assert func() == (target == running), (target, running)
                kernel.write_bytes(notes[target])
                ready.unlink()
                assert not func()
                ready.touch()
                for f, bad in ((kernel, b"bad kernel"), (model, b"not Salami"), (top, b"bad topology")):
                    normal = f.read_bytes()
                    f.write_bytes(bad)
                    assert not func()
                    f.write_bytes(normal)
                assert func()
            print("PASS", target, "matched both checks, rejected two other kernels, bad notes, model, topology and missing readiness")


if __name__ == "__main__":
    if not __debug__ or len(sys.argv) != 4:
        sys.exit("Usage: test-phb110-voice-pair.py USB_BUILD PAIRED_BUILD INSTALLED_KERNEL_NOTES")
    os.umask(0o077)
    test(*(Path(arg).resolve() for arg in sys.argv[1:]))
