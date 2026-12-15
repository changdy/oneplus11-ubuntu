"""Validate the two aggregate log readers without a phone or real pixels."""
import io
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "imx890"))
import shots
import summary

FORMAT = "4096x3072 fourcc=41415270 stride=5120 size=15728640\n"
SAMPLE = "bytes=15728640 mean=72.25 p01=63 p50=71 p99=99 p999=155 neighbour=0.88\n"
END = "camera modules unloaded\n"


def single_trace():
    text = "profile=single-1500\n"
    for case, exp, gain in (("short", 100, 128), ("long", 3400, 128),
                            ("short-repeat", 100, 128), ("gain16", 3400, 15360),
                            ("restore", 100, 128)):
        text += f"single={case} exposure={exp} gain={gain} pattern=0\n"
        text += f"ctrl 9e0903={gain} ok\nctrl 980911={exp} ok\nctrl 9f0903=0 ok\n"
        text += FORMAT + f"STREAMON ok\nfirst {case} seq=0 " + SAMPLE + "STREAMOFF ok\n"
    return text + "single_rc=0\n"


def stream_trace():
    text = "profile=refill-2\n" + FORMAT + "STREAMON ok\n"
    for i, stage in enumerate(("short", "long", "short-repeat")):
        text += f"first {stage} seq={10*i} " + SAMPLE
        for j in range(7, 10):
            text += f"{stage} seq={10*i+j} " + SAMPLE
    return text + "STREAMOFF ok\ncapture_rc=0\n"


class TraceTests(unittest.TestCase):
    def run_report(self, reader, text, stop_trace=None):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            drivers = "IMX890 chip ID 0x0890\nSMMU fault messages=0\n"
            if stop_trace is not None:
                drivers += stop_trace
                (folder / "SOURCES.txt").write_text("stop=quiesce\n")
            (folder / "active.txt").write_text(drivers)
            (folder / "camera.txt").write_text(text)
            with redirect_stdout(io.StringIO()) as output:
                reader.report(folder)
            return output.getvalue()

    def test_singles_separate_from_timeout(self):
        text = single_trace() + "profile=refill-1\ncapture_rc=1\n" + END
        self.assertIn("PASS five", self.run_report(shots, text))
        with self.assertRaises(ValueError):
            self.run_report(summary, text)
        for key in ("seq=0", "gain=128", "bytes=15728640", "single_rc=0", "STREAMOFF ok", END):
            with self.subTest(key=key), self.assertRaises(ValueError):
                self.run_report(shots, text.replace(key, "invalid", 1))

    def test_only_the_last_stream(self):
        prior = "profile=refill-1\nSTREAMON ok\nshort seq=7 " + SAMPLE + "STREAMOFF ok\n"
        text = single_trace() + prior + stream_trace() + END
        self.assertIn("PASS 9 sampled", self.run_report(summary, text))
        with self.assertRaises(ValueError):
            self.run_report(summary, text.replace("short seq=7 " + SAMPLE, "", 2))

    def test_invalid_stream(self):
        text = stream_trace() + END
        for old, new in (("seq=8", "seq=7"), ("bytes=15728640", "bytes=5120"),
                         ("p01=63 p50=71 p99=99 p999=155", "p01=839 p50=839 p99=839 p999=839"),
                         ("capture_rc=0", "capture_rc=1"), ("STREAMOFF ok", "error")):
            with self.subTest(old=old), self.assertRaises(ValueError):
                self.run_report(summary, text.replace(old, new))

    def test_fresh_start_and_reopen(self):
        cycle = stream_trace().split("\n", 1)[1].split("capture_rc=")[0]
        cycle = cycle.replace("STREAMON ok\n", "STREAMON ok\nctrl 9e0903=128 ok\n"
                              "ctrl 980911=100 ok\nctrl 980911=3400 ok\nctrl 980911=100 ok\n")
        cycle += "delivery count=30 first=0 last=29 elapsed_us=5800000 fps=5.00 gaps=0\n"
        text = "profile=stream-1\n" + cycle + "profile=stream-2\n" + cycle
        text += "capture_rc=0\nruntime_status=suspended\n" + END
        self.assertIn("PASS two independent", self.run_report(summary, text))
        for key in ("stream-1", "stream-2", "count=30", "gaps=0", "fps=5.00", "seq=17",
                    "980911=3400", "runtime_status=suspended", "STREAMOFF ok"):
            with self.subTest(key=key), self.assertRaises(ValueError):
                self.run_report(summary, text.replace(key, "invalid", 1))

        stop = "VFE2 rdi0 completed=31 active=2\nCSID2 top=2000 cfg=802bf140 ctrl=0 mask=0\n"
        self.assertIn("PASS RDI0 disabled", self.run_report(summary, text, 2*stop))
        for broken in (stop, 2*stop + "Received wm done for unmapped index\n",
                       stop + stop.replace("ctrl=0", "ctrl=1"), stop + stop.replace("mask=0", "mask=4000")):
            with self.subTest(driver=broken), self.assertRaises(ValueError):
                self.run_report(summary, text, broken)


if __name__ == "__main__":
    unittest.main()
