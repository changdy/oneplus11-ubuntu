"""Check the independent, statistics-only STREAMON trials in a PHB110 trace."""
import re
import sys
from pathlib import Path

from summary import check


CASES = [
    ("short", 100, 128, 0),
    ("long", 3400, 128, 0),
    ("short-repeat", 100, 128, 0),
    ("gain16", 3400, 15360, 0),
    ("restore", 100, 128, 0),
]


def report(folder):
    log = (folder / "camera.txt").read_text()
    active = (folder / "active.txt").read_text()
    check("chip ID 0x0890" in active and "camera modules unloaded" in log,
          "sensor ID or unload not confirmed")
    head, end, _ = log.partition("single_rc=0\n")
    check(end and "profile=single-1500" in head, "single-shot batch incomplete")
    blocks = head.split("single=")[1:]
    check(len(blocks) == len(CASES), "unexpected count")
    data = {}
    for (name, exposure, gain, pattern), block in zip(CASES, blocks):
        check(block.startswith(f"{name} exposure={exposure} gain={gain} pattern={pattern}\n"),
              f"{name} settings")
        check("4096x3072 fourcc=41415270 stride=5120 size=15728640" in block,
              f"{name} format")
        check(block.count("STREAMON ok") == block.count("STREAMOFF ok") == 1 and
              "failed" not in block and "stalled" not in block, f"{name} lifecycle")
        controls = re.findall(r"^ctrl ([0-9a-f]+)=(\d+) ok$", block, re.M)
        check([int(value) for _, value in controls] == [gain, exposure, pattern] and
              len(set(ctrl for ctrl, _ in controls)) == 3, f"{name} controls")
        row = re.findall(rf"^first {name} seq=0 bytes=15728640 mean=([\d.]+) p01=(\d+) "
                         r"p50=(\d+) p99=(\d+) p999=(\d+) neighbour=([\d.]+)$", block, re.M)
        check(len(row) == 1 and block.count(" seq=") == 1, f"{name} missing first buffer")
        avg, low, median, high, top, delta = map(float, row[0])
        check(0 <= avg <= 1023 and 0 <= low <= median <= high <= top <= 1023 and
              0 <= delta <= 1023, f"{name} RAW10 range")
        data[name] = (avg, low, median, high, top)
        print(name, "mean p01 p50 p99 p999", data[name])
    print("PASS five separate RAW10 first buffers, each 15728640 bytes")
    for idx, label in [(0, "mean"), (4, "p999")]:
        short_max = max(data[s][idx] for s in ("short", "short-repeat", "restore"))
        print(f"{label} long minus largest short = {data['long'][idx]-short_max:.2f}")
    print("gain16 p99-p01 =", data["gain16"][3]-data["gain16"][1])
    print("Only single-frame transport checked. Evaluate scene response separately.")


if __name__ == "__main__":
    try:
        report(Path(sys.argv[1]))
    except ValueError as error:
        sys.exit(str(error))
