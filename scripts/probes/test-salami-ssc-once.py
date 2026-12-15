#!/usr/bin/env python3
"""Test the one-boot marker and deadline without touching an actual device."""

import hashlib
import os
import subprocess
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch


trial = runpy.run_path(str(Path(__file__).resolve().parents[1] / "peripherals/run-salami-ssc-once.py"))


class Timing(unittest.TestCase):
    def test_preflight_then_edges(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            image = root / "fixture"
            data = b"abcdefgh" * 32768
            image.write_bytes(data)
            digest = hashlib.sha256(data).hexdigest()
            (root / "SHA256SUMS").write_text(f"{digest}  fixture\n")
            with self.assertRaises(RuntimeError):
                trial["prepare"](root, image)
            self.assertFalse((root / "boot-a.check").exists())
            with patch.dict(trial["prepare"].__globals__, BOOT=digest):
                trial["prepare"](root, image)
                self.assertFalse((root / "armed").exists())
                trial["checked_boot"](root, image)
                for altered in (b"X" + data[1:], data[:-1] + b"X", data + data, data[:8]):
                    image.write_bytes(altered)
                    with self.assertRaises(RuntimeError):
                        trial["checked_boot"](root, image)

    def test_direct_hash(self):
        with tempfile.TemporaryDirectory() as directory:
            image = Path(directory) / "fixture"
            image.write_bytes(b"abcdefgh" * (131072 + 512))
            expected = hashlib.sha256(image.read_bytes()).hexdigest()
            self.assertEqual(trial["boot_digest"](image), expected)
            self.assertEqual(hashlib.sha256(image.read_bytes()).hexdigest(), expected)

    def test_armed_preflight(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            (base / "armed").mkdir()
            with self.assertRaises(RuntimeError):
                trial["prepare"](base, base / "unused")


class Boot(unittest.TestCase):
    """Run the actual shell with fake board files, module loader and service manager."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = base = Path(tmp.name).resolve()
        self.root = root = base / "var/lib/salami-ssc-once"
        root.mkdir(parents=True, mode=0o700)
        (base / "run").mkdir()

        def put(path, content="", *, executable=False):
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content)
            if executable:
                path.chmod(0o700)
            return path

        source = Path(__file__).resolve().parents[1] / "peripherals/run-salami-ssc-once.sh"
        text = source.read_text()
        for prefix in ("/sys/", "/dev/", "/proc/uptime", "/run/", "/var/lib/"):
            text = text.replace(prefix, str(base) + prefix)
        text = text.replace("/usr/sbin/insmod", str(base / "tools/insmod"))
        self.assertNotIn("systemd-run", text)
        text = text.replace("/usr/bin/bwrap", str(base / "tools/bwrap"))
        text = text.replace("/proc/self/status", str(base / "proc/self/status"))
        text = text.replace("PATH=/usr/sbin:", f"PATH={base}/tools:/usr/sbin:")
        text = text.replace("-b $dev", "-f $dev").replace("-c $node", "-f $node")
        text = text.replace("$EUID == 0", "1 == 1").replace("== 0:700", f"== {os.geteuid()}:700")
        self.script = put(root / "bin/run-salami-ssc-once.sh", text)
        self.assertNotIn(" /usr/sbin/insmod", text)
        self.assertNotIn(" -f /dev/fastrpc", text)
        self.uptime = put(base / "proc/uptime", "18.03 3.55\n")
        self.status = put(base / "proc/self/status", "".join(
            f"Cap{k}:\t0000000000000000\n" for k in ("Inh", "Prm", "Eff", "Bnd", "Amb")
        ) + "NoNewPrivs:\t1\n")
        self.dev = put(base / "dev/sda1", "abcdefgh" * 32768)
        put(base / "sys/class/block/sda1/dev", "0:0\n")
        put(base / "sys/class/block/sda1/size", "512\n")
        put(base / "sys/class/block/sda1/uevent", "PARTNAME=boot_a\n")
        put(base / "sys/class/remoteproc/remoteproc0/name", "adsp\n")
        self.state = put(base / "sys/class/remoteproc/remoteproc0/state", "running\n")
        self.node = put(base / "dev/fastrpc-adsp")
        self.marker = root / "armed"

        def stub(program, body):
            return put(base / "tools" / program, f'#!/bin/bash\nset -eu\nbase={base}\n' + body, executable=True)

        stub("uname", f"echo {trial['RELEASE']}\n")
        stub("findmnt", "echo tmpfs\n")
        stub("insmod", '[[ $1 == "' + str(trial["MODULE"]) + '" ]]\ntouch "$base/loaded"\n')
        stub("fuser", 'test -e "$base/busy"\n')
        stub("qrtr-lookup", 'if [[ -f $base/qmi ]]; then echo "400 0 0 5"; fi\n')
        stub("bwrap", """
[[ "$*" == *'--die-with-parent --unshare-pid --cap-drop ALL'* &&
   "$*" == *'--ro-bind '*'/trial/bin --ro-bind '*'/trial/live --bind '*'/trial/live/sensors/persist '* &&
   "$*" == *'--remount-ro / -- /usr/bin/setpriv --no-new-privs --bounding-set=-all'* ]] || exit 9
while [[ $1 != /bin/bash ]]; do shift; done
exec "$@"
""")
        put(root / "bin/salami-ssc-direct", "#!/bin/bash\ntouch " + str(base / "started") + """
set -eu
[[ $SALAMI_SSC_EARLY == 1 && $SALAMI_SSC_SURVEY == 1 && $SALAMI_LIGHT_SECONDS == 10 ]]
[[ $3 == -d && $4 == adsp && $5 == -s && $6 == -R && -f $7/sensors/persist/registry/sns_irq ]]
for name in ambient_light accel gyro mag proximity; do
    echo "SSC direct $name SUID list nonempty"
    echo "SSC direct source $name"
    case $name in
        ambient_light) echo "SSC reading $name 1 12 lux"; echo "SSC reading $name 1000000001 14 lux" ;;
        proximity) echo "SSC reading $name 1 far status=3" ;;
        *) echo "SSC reading $name 1 0 0 1 status=3"; echo "SSC reading $name 1000000001 0 0 1 status=3" ;;
    esac
done
""", executable=True)
        parser = Path(__file__).resolve().with_name("check-salami-light.py").read_text()
        put(root / "bin/check-salami-light.py", parser.replace("/run/systemd/journal/socket", str(base / "unused")))
        put(root / "live/sensors/persist/registry/sns_irq", "{}")
        put(root / "live/dsp/adsp/libsns_direct_channel_skel.so", "fixture")
        self.cfg = put(root / "live/sensors/config/fixture.json", "{}")
        os.utime(self.cfg, (1750315881, 1750315881))
        put(root / "SHA256SUMS", "".join(
            f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.relative_to(root)}\n"
            for p in sorted(root.rglob("*")) if p.is_file()))
        put(root / "boot-a.check", trial["boot_edges"](self.dev) + "\n")
        self.identity = put(base / "board.notes", "fixture")
        trial["pack"](root, [self.identity])
        self.assertFalse(self.marker.exists())
        self.marker.mkdir()

    def launch(self, *, ok=False):
        result = subprocess.run(["/bin/bash", "-p", self.script], stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True, timeout=10)
        self.assertEqual(result.returncode == 0, ok, result.stdout)
        return result.stdout

    def test_once_and_pipe(self):
        self.assertIn("finished rc=0", self.launch(ok=True))
        self.assertTrue((self.base / "loaded").is_file())
        self.assertFalse(self.marker.exists())
        work, = (self.base / "run").glob("salami-als.????????")
        self.assertIn("result=lux_changed", (work / "survey.log").read_text())
        self.assertEqual((work / self.cfg.relative_to(self.root)).stat().st_mtime, 1750315881)
        (self.base / "started").unlink()
        self.launch(ok=True)
        self.assertFalse((self.base / "started").exists())

    def test_loaded(self):
        (self.base / "sys/module/fastrpc").mkdir(parents=True)
        self.launch(ok=True)
        self.assertFalse((self.base / "loaded").exists())

    def test_reject_nonempty_marker(self):
        (self.marker / "keep").touch()
        self.launch()
        self.assertTrue(self.marker.is_dir())
        self.assertFalse((self.base / "loaded").exists())

    def test_late_or_offline(self):
        self.uptime.write_text("26.00 99.0\n")
        self.launch()
        self.assertFalse(self.marker.exists())
        self.marker.mkdir()
        self.uptime.write_text("20.00 90.3\n")
        self.state.write_text("offline\n")
        self.launch()
        self.assertFalse((self.base / "loaded").exists())

    def test_reject_changes(self):
        for path in (self.identity, self.root / "snapshot.tar", self.dev):
            value = path.read_bytes()
            path.write_bytes(b"X" + value[1:])
            self.launch()
            self.assertFalse(self.marker.exists())
            path.write_bytes(value)
            self.marker.mkdir()
        self.assertFalse((self.base / "loaded").exists())

    def test_busy(self):
        (self.base / "busy").touch()
        self.assertIn("in use", self.launch())
        self.assertFalse((self.base / "started").exists())
        self.assertFalse((self.base / "run/salami-als.lock").exists())

    def test_reject_retained_capabilities(self):
        self.status.write_text(self.status.read_text().replace("CapBnd:\t0", "CapBnd:\t1"))
        self.launch()
        self.assertFalse((self.base / "started").exists())

    def test_reject_visible_bus(self):
        socket = self.base / "run/dbus/system_bus_socket"
        socket.parent.mkdir()
        socket.touch()
        self.launch()
        self.assertFalse((self.base / "started").exists())

    def test_existing_lock(self):
        lock = self.base / "run/salami-als.lock"
        lock.touch()
        self.assertIn("competing trial", self.launch())
        self.assertTrue(lock.exists())
        self.assertFalse((self.base / "loaded").exists())

    def test_missing_client_check(self):
        (self.base / "tools/fuser").write_text("#!/bin/bash\nexit 127\n")
        self.assertIn("cannot establish", self.launch())
        self.assertFalse((self.base / "started").exists())

    def test_module_error(self):
        (self.base / "tools/insmod").write_text("#!/bin/bash\nexit 1\n")
        self.assertIn("Skipping early SSC: module", self.launch())
        self.assertFalse((self.base / "started").exists())

    def test_existing_service(self):
        (self.base / "qmi").touch()
        self.assertIn("already published", self.launch())
        self.assertFalse((self.base / "started").exists())

    def test_handoff_too_late(self):
        (self.base / "tools/fuser").write_text(
            f"#!/bin/bash\necho '28.00 23.45' >{self.uptime}\nexit 1\n")
        self.assertIn("missed attachment window", self.launch())
        self.assertFalse((self.base / "started").exists())


if __name__ == "__main__":
    unittest.main()
