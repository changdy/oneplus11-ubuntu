#!/usr/bin/env python3
"""Test the one-boot and Phosh initialization paths on a simulated board."""

import hashlib
import os
import subprocess
import sys
import tarfile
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
        stub("qrtr-lookup", """
if [[ -f $base/qmi ]]; then echo "400 0 0 5"; else echo "400 0 0 1"; fi
""")
        stub("systemctl", """
[[ "$*" == "--no-block start iio-sensor-proxy.service" ]]
[[ -f $base/run/salami-ssc-display.ready && -f $base/qmi ]]
touch "$base/requested"
""")
        stub("sleep", "exit 0\n")
        stub("bwrap", """
[[ "$*" == *'--die-with-parent --unshare-pid --cap-drop ALL'* &&
   "$*" == *'--ro-bind '*'/trial/bin --ro-bind '*'/trial/live --bind '*'/trial/live/sensors/persist '* &&
   "$*" == *'--remount-ro / -- /usr/bin/setpriv --no-new-privs --bounding-set=-all'* ]] || exit 9
while [[ $1 != /bin/bash ]]; do shift; done
exec "$@"
""")
        put(root / "bin/salami-ssc-direct", f"#!/bin/bash\nbase={base}\ntouch {base}/started" + """
set -eu
if [[ -n ${SALAMI_SSC_DISPLAY:-} ]]; then
    [[ $SALAMI_SSC_EARLY == 1 && $SALAMI_SSC_DISPLAY == 1 && $SALAMI_LIGHT_SECONDS == 15 ]]
    [[ -z ${SALAMI_SSC_SURVEY:-} ]]
    if [[ ! -f $base/missing ]]; then touch "$base/qmi"; fi
    if [[ ! -f $base/partial ]]; then echo "SSC display discovery complete"; fi
    if [[ -f $base/failed ]]; then exit 2; fi
    exit 0
fi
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

    def launch(self, *args, ok=False):
        result = subprocess.run(["/bin/bash", "-p", self.script, *args], stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True, timeout=10)
        self.assertEqual(result.returncode == 0, ok, result.stdout)
        return result.stdout

    def prepare_display(self, mobile=False):
        self.marker.rmdir()
        (self.base / "run/salami-ssc-display").mkdir(mode=0o700)
        dest = self.root.with_name("salami-ssc-display")
        # Recreate the unpacked tools manifest. Stub only the stock partition reader.
        stage = self.root / "bin/stage-salami-ssc-live.py"
        stage.write_text("import sys\nassert sys.argv[1:] == ['--direct']\n")
        if mobile:
            matcher = Path(__file__).resolve().parents[1] / "peripherals/match-phb110-board.sh"
            (self.root / "bin/match-phb110-board.sh").write_text(
                matcher.read_text().replace("/sys/", str(self.base) + "/sys/"))
            self.notes = self.base / "sys/kernel/notes"
            self.pair = self.base / "sys/firmware/devicetree/base/oneplus,salami-voice-pair"
            self.notes.parent.mkdir(parents=True)
            self.pair.parent.mkdir(parents=True)
            self.images = []
            rows = []
            for label in ("current", "previous"):
                notes = hashlib.sha256(label.encode()).hexdigest()
                runtime = hashlib.sha256(notes.encode()).hexdigest()
                pair = f"{notes} {runtime}"
                data = bytearray(self.dev.read_bytes())
                data[81920:86016] = label.encode().ljust(4096)
                self.dev.write_bytes(data)
                self.images.append((label.encode(), (pair + "\0").encode(), bytes(data)))
                rows.append(f"{label} {pair} {hashlib.sha256(data).hexdigest()} "
                            f"{trial['boot_edges'](self.dev)} 20 {hashlib.sha256(data[81920:86016]).hexdigest()}\n")
            (self.root / "bin/boards").write_text("".join(rows))
        (self.root / "SHA256SUMS").write_text("".join(
            f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.relative_to(self.root)}\n"
            for p in sorted((self.root / "bin").iterdir())))
        (self.root / "boot-a.check").unlink()
        digest = hashlib.sha256(self.dev.read_bytes()).hexdigest()
        # Like the shell stubs, the stock reader fixture runs on the host.
        # QEMU user mode does not propagate -L to a second ARM interpreter.
        with patch.dict(trial["prepare"].__globals__, BOOT=digest), \
                patch.object(sys, "executable", "/usr/bin/python3"):
            trial["display_snapshot"](self.root, dest, self.dev, [self.identity],
                                      mobile_boot=digest if mobile else None)
        self.script = dest / "bin/run-salami-ssc-once.sh"
        return dest

    def test_mobile_upgrade_and_rollback(self):
        dest = self.prepare_display(mobile=True)
        for notes, pair, image in self.images + self.images[:1]:
            self.notes.write_bytes(notes)
            self.pair.write_bytes(pair)
            self.dev.write_bytes(image)
            self.launch("--display", ok=True)
            (self.base / "run/salami-ssc-display.ready").unlink()
        for target, value in ((self.notes, b"unknown"), (self.pair, self.images[1][1]),
                              (self.dev, self.images[1][2]), (dest / "bin/boards", b"")):
            with self.subTest(target=target):
                original = target.read_bytes()
                target.write_bytes(value)
                self.launch("--display")
                self.assertFalse((self.base / "run/salami-ssc-display.ready").exists())
                target.write_bytes(original)

    def test_display_boot(self):
        dest = self.prepare_display()
        self.assertFalse((dest / "live").exists())
        with tarfile.open(dest / "snapshot.tar") as archive:
            self.assertEqual(archive.getmember(str(self.cfg.relative_to(self.root))).mtime, 1750315881)
        with self.assertRaises(RuntimeError):
            trial["display_snapshot"](self.root, dest, self.dev, [self.identity])
        self.assertIn("desktop proxy requested", self.launch("--display", ok=True))
        self.assertTrue((self.base / "started").exists())
        self.assertTrue((self.base / "requested").exists())
        self.assertFalse((dest / "armed").exists())
        # Repeat with an already published SSC. Do not open FastRPC again.
        (self.base / "started").unlink()
        (self.base / "requested").unlink()
        (self.base / "run/salami-ssc-display.ready").unlink()
        self.launch("--display", ok=True)
        self.assertFalse((self.base / "started").exists())
        self.assertTrue((self.base / "requested").exists())

    def test_display_no_proxy(self):
        self.prepare_display()
        for name in ("busy", "partial", "failed", "missing"):
            with self.subTest(name=name):
                flag = self.base / name
                flag.touch()
                self.launch("--display")
                flag.unlink()
                (self.base / "qmi").unlink(missing_ok=True)
                self.assertFalse((self.base / "run/salami-ssc-display.ready").exists())
                self.assertFalse((self.base / "requested").exists())

    def test_display_trial_or_late(self):
        self.prepare_display()
        self.marker.mkdir()
        self.assertIn("one-boot trial armed", self.launch("--display"))
        self.marker.rmdir()
        self.uptime.write_text("26.00 3.55\n")
        self.assertIn("late start", self.launch("--display"))
        self.assertFalse((self.base / "started").exists())
        self.assertFalse((self.base / "requested").exists())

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
