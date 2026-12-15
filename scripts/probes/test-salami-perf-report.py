"""Synthetic captures for the PHB110 RAM performance report."""
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import runpy
from tempfile import TemporaryDirectory
import unittest

from salami_camera_log import MODE

report = runpy.run_path(str(Path(__file__).with_name("report-salami-perf.py")))["report"]


def fixture():
    camera, kernel = [], ["chip ID 0x0890", "chip ID 0x0709"]
    for name, bus in (("imx890", 15), ("imx709", 16)):
        chip, phy, path, width, height, stride, code = MODE[name]
        size = height * stride
        camera.extend([
            f"profile={name}-dc-fast", f"cci={bus} active policy=auto", "cpu0 latency_us=1000",
            "sampling=fast stage_frames=100", f"msm_csiphy{phy} /dev/a", f"msm_csid{path} /dev/b",
            f"msm_vfe{path}_rdi0 /dev/c", f"msm_vfe{path}_video0 /dev/d",
            f"{width}x{height} fourcc={code} stride={stride} size={size}", "STREAMON ok", "ctrl 9e0903=128 ok",
        ])
        for i, stage in enumerate(("short", "long", "short-repeat")):
            long_lines = 3400 if name == "imx890" else 2200
            camera.append(f"ctrl 980911={long_lines if i == 1 else 100} ok")
            for j in (0, 97, 98, 99):
                camera.append(("" if j else "first ") + f"{stage} seq={100*i+j} bytes={size} mean=64.00 "
                              "p01=63 p50=64 p99=65 p999=66 neighbour=0.30")
        camera.extend([
            "STREAMOFF ok", "intervals_over_50ms=0 buffers=4", "sampled_frames=300 adjacent_equal_stats=0",
            "delivery count=300 first=0 last=299 elapsed_us=9966667 fps=30.00 gaps=0",
            "timing_us total_poll=9100000 dequeue=200 sample=500000 requeue=400 min_interval=33000 max_interval=34000",
            "cpu0 restored_us=0", f"cci={bus} restored=auto", f"result={name} rc=0", f"cci={bus} idle=suspended",
        ])
        kernel.extend([
            f"PHB110 perf allocator=dc bytes={size}", f"CSID{path} PHY{phy} rx_cfg0=0x123",
            "PHB110 perf prepare_n=300 prepare_ns=100000 finish_n=301 finish_ns=105000",
            f"VFE{path} wm23 cfg=1 overflow=0 size=0 debug=0", f"VFE{path} rdi0 completed=301 active=2",
            f"CSID{path} unmap vc=0 packets=100000 ecc=0 crc=0", f"CSID{path} top=0 ctrl=0 mask=0",
            f"CSID{path} done_irqs=301 crc_at_1_10_20_30=0/0/0/0",
        ])
        if name == "imx890":
            kernel.append("mode=1 frame count=46/49 read err=0")
        else:
            kernel.extend([f"{name} chip ID 0x{chip}", f"{name} stop=0 rails=0"])
    camera.extend(["capture_rc=0", "unbinding imx890", "cci=15 active policy=auto",
                   "cci=15 restored=auto", "camera modules unloaded"])
    kernel.extend(["SMMU fault messages=0", "Kernel warnings=0"])
    return {"SOURCES": "aux=imx709\naux_cci=stream\nperf=sg-dc\nlatency=cpu0\nfast=300",
            "camera": "\n".join(camera), "active": "\n".join(kernel), "drivers": "\n".join(kernel),
            "status": "finished rc=0"}


class PerfReport(unittest.TestCase):
    def run_report(self, data):
        with TemporaryDirectory() as tmp, redirect_stdout(StringIO()) as out:
            for name, contents in data.items():
                (Path(tmp)/f"{name}.txt").write_text(contents)
            report(Path(tmp))
            return out.getvalue()

    def test_shared_csid(self):
        self.assertIn("PASS RAW10", self.run_report(fixture()))

    def test_detect_corruption(self):
        for file, before, after, reason in (
            ("camera", "30.00", "60.00", "delivery rate"),
            ("camera", "last=299", "last=298", "sequence"),
            ("camera", "ctrl 980911=3400 ok", "ctrl 980911=3400 failed errno=110", "controls"),
            ("camera", "restored_us=0", "restored_us=1000", "restoration"),
            ("camera", "sampled_frames=300", "sampled_frames=12", "statistics"),
            ("camera", "over_50ms=0", "over_50ms=1", "histogram"),
            ("active", "allocator=dc", "allocator=sg", "allocator"),
            ("active", "PHY2", "PHY3", "CSI input"),
            ("active", "finish_n=301", "finish_n=299", "DMA callback"),
            ("active", "crc=0", "crc=1", "CSI error"),
            ("drivers", "Kernel warnings=0", "Kernel warnings=1", "warning count"),
            ("drivers", "Kernel warnings=0", "Kernel warnings=0\nModules linked in: imx890", "diagnostics"),
            ("drivers", "messages=0", "messages=1", "diagnostics"),
            ("camera", "camera modules unloaded", "", "teardown"),
        ):
            with self.subTest(before=before):
                data = fixture()
                data[file] = data[file].replace(before, after, 1)
                with self.assertRaisesRegex(ValueError, reason):
                    self.run_report(data)


if __name__ == "__main__":
    unittest.main()
