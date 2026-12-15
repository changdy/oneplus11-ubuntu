"""Exercise the offline log checker with synthetic data only."""
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from tempfile import TemporaryDirectory
import runpy
import unittest

checker = runpy.run_path(str(Path(__file__).with_name("report-salami-aux.py")))


def fixture():
    sensors = ("s5k3p9", "imx581", "imx709")
    kernel = ["SMMU fault messages=0"]
    log = []
    for name in sensors:
        kernel.append(f"{name} chip ID 0x{checker['MODE'][name][0]}")
    for n in (1, 2):
        log.append(f"aux_cycle={n}")
        for name in sensors:
            chip, phy, path, w, h, stride, fourcc = checker["MODE"][name]
            bus = 15 if name == "imx581" else 16
            kernel.extend([
                f"{name} chip ID 0x{chip}", f"{name} stop=0 rails=0",
                f"CSID{path} PHY{phy} rx_cfg0=0x123",
                f"CSID{path} top=0 ctrl=0 mask=0",
                f"VFE{path} wm23 cfg=1 overflow=0 size=0 debug=0",
                f"VFE{path} rdi0 completed=31 active=2",
                f"CSID{path} unmap vc=0 packets=123456 ecc=0 crc=0",
                f"CSID{path} done_irqs=31 crc_at_1_10_20_30=0/0/0/0",
            ])
            log.extend([
                f"profile={name}", f"cci={bus} active policy=auto",
                f"msm_csiphy{phy} /dev/a", f"msm_csid{path} /dev/b",
                f"msm_vfe{path}_rdi0 /dev/c", f"msm_vfe{path}_video0 /dev/d",
                f"{w}x{h} fourcc={fourcc} stride={stride} size={stride*h}",
                "STREAMON ok", "ctrl 9e0903=128 ok",
            ])
            for i, stage in enumerate(("short", "long", "short-repeat")):
                log.append(f"ctrl 980911={2200 if i == 1 else 100} ok")
                for j in range(7, 10):
                    log.append(f"{stage} seq={10*i+j} bytes={stride*h} mean={70 if i==1 else 64}.00 "
                               f"p01=63 p50=64 p99=75 p999={150 if i==1 else 81} neighbour=1.0")
            log.extend([
                "STREAMOFF ok", "delivery count=30 first=0 last=29 elapsed_us=2900000 fps=10.00 gaps=0",
                f"cci={bus} restored=auto", f"result={name} rc=0", f"cci={bus} idle=suspended",
            ])
    log.extend(["capture_rc=0", "camera modules unloaded"])
    return {
        "SOURCES.txt": "aux=s5k3p9 imx581 imx709\naux_cycles=2\naux_cci=stream\n",
        "camera.txt": "\n".join(log), "active.txt": "\n".join(kernel),
        "drivers.txt": "SMMU fault messages=0", "status.txt": "finished rc=0",
    }


class ReportTest(unittest.TestCase):
    def run_report(self, data):
        with TemporaryDirectory() as tmp, redirect_stdout(StringIO()):
            for name, contents in data.items():
                (Path(tmp) / name).write_text(contents)
            checker["report"](Path(tmp))

    def test_complete(self):
        self.run_report(fixture())

    def test_rejects_faults(self):
        for filename, original, broken, reason in (
            ("camera", "stride=5008", "stride=5000", "RAW10 layout"),
            ("camera", "gaps=0", "gaps=1", "incomplete 30-frame sequence"),
            ("camera", "ctrl 980911=100 ok", "ctrl 980911=100 failed errno=110", "stream or controls"),
            ("camera", "idle=suspended", "idle=active", "CCI power state"),
            ("camera", "profile=imx581", "profile=imx709", "reordered profiles"),
            ("active", "crc_at_1_10_20_30=0/0/0/0", "crc_at_1_10_20_30=1/0/0/0", "CSI error counters"),
            ("active", "overflow=0", "overflow=1", "VFE overflow/size"),
            ("active", "imx709 stop=0 rails=0", "imx709 stop=0 rails=2", "sensor stop"),
            ("drivers", "SMMU fault messages=0", "SMMU fault messages=1", "kernel diagnostics"),
            ("camera", "camera modules unloaded", "rmmod failed", "module teardown"),
        ):
            with self.subTest(reason=reason):
                data = fixture()
                filename += ".txt"
                self.assertIn(original, data[filename])
                data[filename] = data[filename].replace(original, broken, 1)
                with self.assertRaisesRegex(ValueError, reason):
                    self.run_report(data)


if __name__ == "__main__":
    unittest.main()
