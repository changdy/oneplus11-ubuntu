"""Checks shared by the PHB110 RAM camera log readers."""
import re
from statistics import median

# Chip ID, CSIPHY, CSID/VFE, visible width, height, aligned packed stride, fourcc.
AUX = {
    "s5k3p9": ("3109", 4, 0, 2304, 1728, 2880, "41416770"),
    "imx581": ("0581", 1, 1, 4000, 3000, 5008, "41415270"),
    "imx709": ("0709", 3, 2, 3136, 2352, 3920, "41415270"),
}
MODE = {**AUX, "imx890": ("0890", 2, 2, 4096, 3072, 5120, "41415270")}


def check(condition, message):
    if not condition:
        raise ValueError(message)


def check_capture(name, block, frames=30, profile=None):
    _, phy, path, w, h, stride, fourcc = MODE[name]
    lines = block.splitlines()
    check(lines[0] == (profile or name), "wrong sensor")
    check(all(f"{node} /dev/" in block for node in (
        f"msm_csiphy{phy}", f"msm_csid{path}", f"msm_vfe{path}_rdi0", f"msm_vfe{path}_video0"
    )), "media graph")
    check(f"{w}x{h} fourcc={fourcc} stride={stride} size={stride*h}" in lines, "RAW10 layout")
    times = re.findall(fr"^delivery count={frames} first=0 last={frames-1} elapsed_us=(\d+) fps=([\d.]+) gaps=0$", block, re.M)
    check(len(times) == 1, f"incomplete {frames}-frame sequence")
    elapsed, fps = times[0]
    check(int(elapsed) > 0 and abs((frames-1)*1000000 / int(elapsed) - float(fps)) < .0051, "delivery rate")
    step = frames // 3
    stages = ("short", "long", "short-repeat")
    if profile:
        first = re.findall(r"^first (\S+) seq=(\d+) bytes=(\d+) mean=", block, re.M)
        check(first == [(stage, str(i*step), str(h*stride)) for i, stage in enumerate(stages)], "initial samples")
    rows = re.findall(r"^(\S+) seq=(\d+) bytes=(\d+) mean=([\d.]+) p01=(\d+) p50=(\d+) "
                      r"p99=(\d+) p999=(\d+) neighbour=([\d.]+)$", block, re.M)
    check([(r[0], int(r[1])) for r in rows] == [
        (stage, step*i+j) for i, stage in enumerate(stages) for j in range(step-3, step)
    ], "unexpected samples")
    for _, _, size, avg, low, mid, high, top, diff in rows:
        check(int(size) == h*stride and 0 <= int(low) <= int(mid) <= int(high) <= int(top) <= 1023
              and 0 <= float(avg) <= 1023 and 0 <= float(diff) <= 1023, "invalid RAW10 statistic")
    for column, label in ((3, "mean"), (7, "p999")):
        values = [float(r[column]) for r in rows]
        print(label, [median(values[i:i+3]) for i in (0, 3, 6)], end=" ")
    print(f"{frames} frames {fps} fps")
    long_lines = 3400 if name == "imx890" else 2200
    check([line for line in lines if line.startswith(("ctrl ", "STREAM"))] == [
        "STREAMON ok", "ctrl 9e0903=128 ok", "ctrl 980911=100 ok", f"ctrl 980911={long_lines} ok",
        "ctrl 980911=100 ok", "STREAMOFF ok"
    ], "stream or controls")
    check(f"result={name} rc=0" in lines, "stream result")


def check_rx(name, cycle, repeats, drivers, checkpoints, frames=30, per_stream=False):
    chip, phy, path, *_ = MODE[name]
    if name == "imx890":
        check(drivers.count("mode=1 frame count=") == repeats and drivers.count("read err=0") == repeats,
              "primary sensor frame counter")
    else:
        check(drivers.count(f"{name} chip ID 0x{chip}") == repeats + (not per_stream), "probe and stream ID")
        check(drivers.count(f"{name} stop=0 rails=0") == repeats, "sensor stop")
    check(drivers.count(f"CSID{path} PHY{phy} rx_cfg0=") == repeats, "CSI input")
    check(len(re.findall(fr"CSID{path} top=.* ctrl=0 mask=0$", drivers, re.M)) == repeats,
          "RDI0 stop or IRQ mask")
    check(len(re.findall(fr"VFE{path} wm23 .* overflow=0 size=0 ", drivers)) == repeats, "VFE overflow/size")
    completions = re.findall(fr"VFE{path} rdi0 completed=(\d+) ", drivers)
    check(len(completions) == repeats and int(completions[cycle]) >= frames, "VFE completion count")
    counters = re.findall(fr"CSID{path} unmap .* packets=(\d+) ecc=(\w+) crc=(\w+)", drivers)
    check(len(counters) == repeats, "missing receiver counts")
    packets, ecc, crc = counters[cycle]
    print(f"  packets={packets} ECC={int(ecc,16)} CRC={int(crc,16)}", end=" ")
    samples = []
    if checkpoints:
        series = re.findall(fr"CSID{path} done_irqs=(\d+) crc_at_1_10_20_30=([\d/]+)", drivers)
        check(len(series) == repeats and int(series[cycle][0]) >= frames, "missing CRC checkpoints")
        samples = list(map(int, series[cycle][1].split("/")))
        check(len(samples) == 4, "invalid CRC series")
        print("CRC checkpoints", samples, end="")
    print()
    check(int(packets) > 0 and not (int(ecc, 16) or int(crc, 16) or any(samples)), "CSI error counters")
