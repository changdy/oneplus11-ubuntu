#!/usr/bin/env python3
"""Sample DPU command-mode IRQ counters in the protected Salami boot observer."""

import os
from pathlib import Path
import re
import time


IRQ_LINE = re.compile(r"IRQ=\[(\d+), (\d+)\] count:(-?\d+) cb:(\S+)(?:\s+.*)?")
CALLBACKS = {
    "dpu_encoder_phys_cmd_ctl_start_irq": "ctl_start",
    "dpu_encoder_phys_cmd_pp_tx_done_irq": "tx_done",
    "dpu_encoder_phys_cmd_te_rd_ptr_irq": "te_read",
    "dpu_encoder_phys_cmd_underrun_irq": "underrun",
}


def sample(sysfs):
    outputs = sorted((sysfs / "class/drm").glob("card*-DSI-*"))
    if len(outputs) != 1:
        return None, {}, f"dsi-connectors={len(outputs)}"
    connector = outputs[0].name
    card = re.fullmatch(r"card(\d+)-DSI-\d+", connector)
    if not card:
        return None, {}, "unknown-connector"
    path = sysfs / "kernel/debug/dri" / card[1] / "debug/core_irq"
    try:
        with path.open(encoding="ascii") as counters:
            inode = os.fstat(counters.fileno())
            raw = counters.read().splitlines()
    except OSError as error:
        return None, {}, f"{connector} core_irq_errno={error.errno}"
    counts = {}
    for line in raw:
        match = IRQ_LINE.fullmatch(line)
        if match:
            reg, bit, count, callback = match.groups()
            event = CALLBACKS.get(callback.split(".", 1)[0])
            if event:
                counts[(event, int(reg), int(bit))] = int(count)
    return (connector, inode.st_dev, inode.st_ino), counts, connector


def report_line(now, current, previous):
    device, counts, status = current
    old_device, old_counts, _ = previous
    fields = [f"PANEL_DPU_IRQ up={now:.2f}", status]
    if device and not counts:
        fields.append("no-named-command-callback")
    for key, count in sorted(counts.items()):
        event, reg, bit = key
        old = old_counts.get(key) if old_device == device else None
        delta = str(count - old) if old is not None and 0 <= old <= count else "na"
        fields.append(f"{event}[{reg},{bit}]={count}/{delta}")
    return " ".join(fields)


def main():
    previous = (None, {}, "")
    while (now := time.clock_gettime(time.CLOCK_BOOTTIME)) < 170:
        current = sample(Path("/sys"))
        line = report_line(now, current, previous)
        print(line, flush=True)
        try:
            with open("/dev/kmsg", "wb", buffering=0) as kernel_log:
                kernel_log.write(f"<6>{line}\n".encode("ascii"))
        except OSError:
            pass
        previous = current
        time.sleep(4)


if __name__ == "__main__":
    main()
