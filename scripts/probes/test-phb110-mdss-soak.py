#!/usr/bin/env python3
"""Run D and G ARM64 display cycles with changing simulated ICC consumers.

Arguments match test-phb110-mdss-path.py. These are serial, synchronous
mock transactions. The test cannot measure idle time or firmware behavior.
"""
from pathlib import Path
import runpy
import sys
import tempfile

if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Run with assertions enabled")
    kernel, database, d, g = (Path(s).resolve() for s in sys.argv[1:])
    here = Path(__file__).resolve()
    path = runpy.run_path(str(here.with_name("test-phb110-mdss-path.py")))
    for label, pkg in (("D", d), ("G", g)):
        with tempfile.TemporaryDirectory() as raw:
            td = Path(raw)
            print("Testing", label, flush=True)
            src = path["assemble"](td, kernel, pkg, label, database.read_text())
            # Model an outstanding MM0 batch after a simulated timeout. The
            # overlap check must then reject the ICC rollback before it can
            # replace the mock's saved command. Only edit the mock transport.
            mock = "static int rpmh_write_batch("
            i = src.index(mock)
            j = src.index("\n}", i)
            transport = src[i:j]
            marker = "if (active_result) {"
            assert transport.count(marker) == 1 and "late_count = n;" in transport
            src = src[:i] + transport.replace(marker, marker + "\n\t\tblocked = true;") + src[j:]
            main = "\nint main(void)\n"
            assert src.count(main) == 1
            src = src.replace(main, "\nstatic int original_matrix(void)\n")
            src += "\n" + here.with_suffix(".c").read_text()
            path["LAB"]["run"](td, "soak", src, label)
