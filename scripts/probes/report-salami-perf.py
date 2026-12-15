"""Cross-check PHB110 camera performance logs offline. No device access."""
from pathlib import Path
import re
import sys

from salami_camera_log import AUX, MODE, check, check_capture, check_rx


def profiles(fields):
    sensors = fields["aux"].split()
    check(fields.get("perf") == "sg-dc" and fields.get("aux_cci") == "stream"
          and sensors and set(sensors) <= AUX.keys() and len(set(sensors)) == len(sensors),
          "unexpected performance manifest")
    if "fast" in fields:
        check(fields["fast"] == "300" and fields.get("latency") == "cpu0", "unknown fast mode")
        for name in ["imx890", *sensors]:
            yield name, "dc", "fast", 1000 if name in ("imx890", "imx709") else 0
    elif "latency" in fields:
        check(fields["latency"] == "cpu0", "unknown latency test")
        for name in ["imx890", *sensors]:
            for limit in ((0, 1000, 100, 0) if name in ("imx890", "imx709") else (0,)):
                yield name, "dc", "steady", limit
    else:
        yield "imx890", "sg", "full", None
        yield "imx890", "dc", "full", None
        yield "imx890", "dc", "sparse", None
        for name in ["imx890", *sensors]:
            yield name, "dc", "steady", None


def timing(block, kernel, alloc, size, frames):
    check(kernel.startswith(f"{alloc} bytes={size}\n"), "wrong allocator or plane size")
    stats = re.findall(r"PHB110 perf prepare_n=(\d+) prepare_ns=(\d+) finish_n=(\d+) finish_ns=(\d+)",
                       kernel)
    check(len(stats) == 1, "missing DMA timings")
    pn, pt, fn, ft = map(int, stats[0])
    # IRQ completions can be ahead of DQBUF by up to the outstanding queue.
    check(pn == frames and frames <= fn <= frames+4 and min(pt, ft) > 0, "DMA callback counts")
    times = re.findall(r"^timing_us total_poll=(\d+) dequeue=(\d+) sample=(\d+) requeue=(\d+) "
                       r"min_interval=(\d+) max_interval=(\d+)$", block, re.M)
    check(len(times) == 1, "missing userspace timings")
    poll, dq, sample, q, lo, hi = map(int, times[0])
    elapsed = int(re.search(r"elapsed_us=(\d+)", block)[1])
    check(0 < lo*(frames-1) <= elapsed <= hi*(frames-1) and min(poll, dq, sample, q) > 0, "timing bounds")
    print(f"  QBUF {q/frames/1000:.3f} ms, DMA prepare {pt/pn/1e6:.3f} ms, finish {ft/fn/1e6:.3f} ms, "
          f"sampling total {sample/1000:.2f} ms, interval {lo/1000:.2f}..{hi/1000:.2f} ms")
    return hi


def stream(block, kernel, name, alloc, method, limit):
    profile = f"{name}-{alloc}-{method}"
    frames = {"fast": 300, "steady": 120}.get(method, 30)
    print(profile, f"latency_us={limit}" if limit is not None else "", end=" ")
    check_capture(name, block, frames, profile)
    lines = block.splitlines()
    check(f"sampling={method} stage_frames={frames//3}" in lines, "sampling schedule")
    bus = 15 if name in ("imx890", "imx581") else 16
    check([x for x in lines if x.startswith("cci=")] == [
        f"cci={bus} active policy=auto", f"cci={bus} restored=auto", f"cci={bus} idle=suspended"
    ], "CCI power policy or suspend")
    check_rx(name, 0, 1, kernel, True, frames, per_stream=True)
    height, stride = MODE[name][4:6]
    high = timing(block, kernel, alloc, height*stride, frames)
    if limit is not None:
        check([x for x in lines if x.startswith("cpu0 ")] == [
            f"cpu0 latency_us={limit}", "cpu0 restored_us=0"
        ], "CPU0 latency or restoration")
        counts = re.findall(r"^intervals_over_50ms=(\d+) buffers=4$", block, re.M)
        check(len(counts) == 1 and int(counts[0]) < frames
              and (int(counts[0]) > 0) == (high > 50000), "interval histogram or buffer count")
        print(f"  {counts[0]}/{frames-1} intervals over 50 ms")
    if method == "fast":
        rows = re.findall(r"^sampled_frames=300 adjacent_equal_stats=(\d+)$", block, re.M)
        check(len(rows) == 1 and int(rows[0]) < frames-1, "missing or constant frame statistics")
        print(f"  adjacent equal sum and difference: {rows[0]}/{frames-1}")


def report(folder):
    fields = dict(s.split("=", 1) for s in (folder/"SOURCES.txt").read_text().splitlines() if "=" in s)
    expected = list(profiles(fields))
    log = (folder/"camera.txt").read_text()
    streams, _, teardown = log.partition("capture_rc=")
    blocks = streams.split("profile=")[1:]
    active = (folder/"active.txt").read_text()
    probe, *captures = active.split("PHB110 perf allocator=")
    check(len(blocks) == len(captures) == len(expected), "incomplete performance log")
    for name in ("imx890", *fields["aux"].split()):
        check(probe.count(f"chip ID 0x{MODE[name][0]}") == 1, f"{name} probe")
    errors = []
    for i, (block, capture, args) in enumerate(zip(blocks, captures, expected), 1):
        try:
            stream(block, capture, *args)
        except ValueError as error:
            print("FAIL", error)
            errors.append(f"stream {i} {error}")
    for snapshot in ("active.txt", "drivers.txt"):
        kernel = (folder/snapshot).read_text()
        if re.findall(r"^SMMU fault messages=(\d+)$", kernel, re.M) != ["0"] or re.search(
                "unmapped index|Missing ready buf|pipeline stop failed|timed out|timeout|failed to write|"
                "Modules linked in:|clk_branch_wait|clk_core_enable|status stuck",
                kernel, re.I):
            errors.append(f"kernel diagnostics in {snapshot}")
        warnings = re.findall(r"^Kernel warnings=(\d+)$", kernel, re.M)
        if (warnings or "fast" in fields) and warnings != ["0"]:
            errors.append(f"kernel warning count in {snapshot}")
    expected_end = ["0", "camera modules unloaded"]
    if "unbinding imx890" in teardown or "fast" in fields:
        expected_end[1:1] = ["unbinding imx890", "cci=15 active policy=auto", "cci=15 restored=auto"]
    if teardown.splitlines() != expected_end:
        errors.append("capture or teardown")
    if (folder/"status.txt").read_text().strip() != "finished rc=0":
        errors.append("RAM status")
    check(not errors, ", ".join(errors))
    print("PASS RAW10 delivery, timings, controls, CSI counters, power restoration and teardown")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(f"Usage: {sys.argv[0]} LOG_DIR")
    try:
        report(Path(sys.argv[1]))
    except (ValueError, KeyError, OSError) as error:
        sys.exit(str(error))
