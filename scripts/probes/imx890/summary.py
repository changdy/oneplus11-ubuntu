"""Summarise the aggregate-only RAM trace. This never opens a video device."""
import re
import statistics
import sys
from pathlib import Path


def check(valid, reason):
    if not valid:
        raise ValueError(reason)


def report(folder):
    log = (folder / "camera.txt").read_text()
    drivers = (folder / "active.txt").read_text()
    check("chip ID 0x0890" in drivers, "IMX890 not identified")
    check("camera modules unloaded" in log, "unload not confirmed")
    check(re.search(r"^capture_rc=0$", log, re.M), "capture failed, see camera.txt")
    # Each STREAMON restarts the sequence. The RAM script stops retrying
    # after a complete stream. Do not stitch partial attempts together.
    if "profile=stream-" in log:
        cycles = log.split("profile=")[1:]
        check([c.partition("\n")[0] for c in cycles] == ["stream-1", "stream-2"],
              "missing or unexpected stream cycle")
        for cycle in cycles:
            print("stream profile", cycle.splitlines()[0])
            timing = re.findall(r"^delivery count=30 first=0 last=29 elapsed_us=(\d+) "
                                r"fps=(\d+\.\d+) gaps=0$", cycle, re.M)
            check(len(timing) == 1, "incomplete or discontinuous delivery")
            elapsed, fps = timing[0]
            check(int(elapsed) > 0 and abs(29000000/int(elapsed)-float(fps)) <= 0.0051,
                  "inconsistent VFE delivery rate")
            print(f"30 frames, {elapsed} us from first to last, {fps} fps")
            summarize_stream(cycle, restart=True)
        check("runtime_status=suspended" in log and "SMMU fault messages=0" in drivers,
              "check runtime PM and SMMU")
        manifest = folder / "SOURCES.txt"
        if manifest.exists() and "stop=quiesce" in manifest.read_text().splitlines():
            check(drivers.count("VFE2 rdi0 completed=") == 2 and
                  len(re.findall(r"CSID2 top=.* ctrl=0 mask=0$", drivers, re.M)) == 2,
                  "RDI0 or buffer interrupt still active at stop")
            check(not re.search(r"unmapped index|Missing ready buf|pipeline stop failed", drivers),
                  "unexpected completion or stop failure")
            print("PASS RDI0 disabled, IRQ masked and no late delivery warnings")
        elif "unmapped index" in drivers:
            print("WARN late completion after write master release")
        print("PASS two independent 30-frame streams")
    else:
        if "profile=" in log:
            log = log.rsplit("profile=", 1)[1]
            print("stream profile", log.splitlines()[0])
        summarize_stream(log)


def summarize_stream(log, restart=False):
    check(log.count("STREAMON ok") == log.count("STREAMOFF ok") == 1 and
          "stalled" not in log and "single=" not in log, "incomplete V4L2 stream lifecycle")
    check(re.search(r"^4096x3072 fourcc=(41414270|41415270) stride=5120 size=15728640$", log, re.M),
          "unexpected frame format")
    rows = re.findall(r"^(\S+) seq=(\d+) bytes=(\d+) mean=([\d.]+) p01=(\d+) p50=(\d+) "
                      r"p99=(\d+) p999=(\d+) neighbour=([\d.]+)$", log, re.M)
    prev = -1
    groups = {}
    for stage, seq, size, avg, low, median, high, top, diff in rows:
        check(int(size) == 15728640 and int(seq) > prev, "invalid frame length or sequence")
        check(0 <= int(low) <= int(median) <= int(high) <= int(top) <= 1023, "invalid quantiles")
        check(0 <= float(avg) <= 1023 and 0 <= float(diff) <= 1023, "invalid RAW10 statistic")
        prev = int(seq)
        groups.setdefault(stage, []).append((float(avg), int(low), int(median), int(high), int(top)))
    stages = ["short", "long", "short-repeat"]
    if restart:
        check([(r[0], int(r[1])) for r in rows] ==
              [(stage, 10*i+j) for i, stage in enumerate(stages) for j in (7, 8, 9)],
              "unexpected sampling windows")
        check(re.findall(r"^ctrl 980911=(\d+) ok$", log, re.M) == ["100", "3400", "100"] and
              "ctrl 9e0903=128 ok" in log, "unexpected exposure or gain")
    if "pattern2" in groups:
        stages.append("pattern2")
    check(list(groups) == stages and all(len(x) == 3 for x in groups.values()), "incomplete stages")
    for stage, frames in groups.items():
        print(stage, "medians (mean, p01, p50, p99, p999)", tuple(map(statistics.median, zip(*frames))))
    check(any(frame[1] < frame[4] for stage in stages[:3] for frame in groups[stage]),
          "no scene contrast in the sampled percentiles")
    for col, name in [(0, "mean"), (4, "p999")]:
        lower = min(frame[col] for frame in groups["long"])
        upper = max(frame[col] for s in ("short", "short-repeat") for frame in groups[s])
        print(f"{name} min(long) minus max(both short sets) = {lower-upper:.2f}")
    print(f"PASS {len(rows)} sampled frames, sequence and payload. Inspect contrast before judging scene response.")


if __name__ == "__main__":
    try:
        report(Path(sys.argv[1]))
    except ValueError as error:
        sys.exit(str(error))
