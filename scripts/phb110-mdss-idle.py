#!/usr/bin/env python3
"""One bounded display runtime-PM window on the PHB110 lab F kernel.

The caller checks the paired device, boot image, workload and phone calls.
Run under a transient unit. Never blank the panel or change the boot floor.
"""
import argparse
import hashlib
from pathlib import Path
import re
import signal
import subprocess
import time
import uuid
from typing import NamedTuple

NOTES = "40bb91da39d468706168dfb2e33a7eae4eedec4d47abec746e3756ee6dacff29"
MSM = "d582336fbde8af1fdcd9fcc2e861c219cbf3eb38"
PM = Path("/sys/bus/platform/devices/ae00000.display-subsystem/power")
TRACE = Path("/sys/kernel/debug/interconnect/salami_mm_history")
BOOT = Path("/proc/sys/kernel/random/boot_id")
MM0, ZERO, MINIMUM, RESUME = 0x50030, 0x40000000, 0x60004001, 0x600001DF
MM1 = 0x50034


def require(ok, reason):
    if not ok:
        raise RuntimeError(reason)


class Event(NamedTuple):
    ns: int
    pid: int
    source: str
    event: str
    addr: int
    a: int
    b: int
    ret: int
    published: int


def history(text):
    header, columns, *lines = text.splitlines()
    require(header == f"frozen=0 count={len(lines)}" and lines, "frozen or partial trace")
    require(columns == "ns pid origin event addr a b ret published_ns", "trace format")
    events = []
    for line in lines:
        ns, pid, source, event, *fields = line.split()
        row = Event(int(ns), int(pid), source, event, *(int(x, 0) for x in fields))
        require(row.ret == 0, f"{event} returned {row.ret}")
        events.append(row)
    return events


def receipt(rows, vote, floored):
    """Bind the IRQ to this publication and the result to this task."""
    pos = rows.index(vote)
    irq = None
    for row in rows[pos+1:]:
        if row.event == "vote" and row.addr == MM0:
            break
        if row.event == "irq-rr" and row.addr == MM0:
            require(not irq and row.a == vote.b and row.b == 0x10101
                    and vote.ns <= row.published <= row.ns, "wrong or stale MM0 IRQ")
            irq = row
        if row.event == "result" and row.pid == vote.pid:
            require(irq and row.ns >= irq.ns and row.source == vote.source
                    and row.a == 1 and row.b == floored, "MM0 result mismatch")
            return irq.ns - irq.published, row.ns
    raise RuntimeError("incomplete MM0 transaction")


def ready(rows):
    releases = [r for r in rows if r.event == "release"]
    markers = [r for r in rows if r.event == "runtime-ready"]
    require(len(releases) == len(markers) == 1, "missing or ambiguous F handoff")
    rel, mark = releases[0], markers[0]
    require(rel.ns >= 120_000_000_000 and (rel.addr, rel.a, rel.b) == (0, 2, 1)
            and mark.ns > rel.ns and mark.pid == rel.pid
            and (mark.addr, mark.a, mark.b) == (MM0, 1, 1), "wrong F handoff")
    frames = [r.ns for r in rows if r.event == "dsi-frame" and r.addr == MM0]
    require(frames and frames[0] < rel.ns, "no confirmed frame")
    # The greeter's idle timer is independent of the kernel's boot floor.
    # MM1 alone can be withdrawn after the panel has already gone dark.
    acks = [r for r in rows if r.event == "irq-rr" and r.addr == MM1
            and r.a == ZERO and 120_000_000_000 <= r.published <= r.ns < rel.ns]
    require(len(acks) == 1 and acks[0].b == 0x10101, "no unique MM1 release ACK")
    votes = [r for r in rows if r.event == "vote" and r.addr == MM0]
    prior = [r for r in votes if r.ns < rel.ns]
    require(prior and prior[-1].a & (1 << 29) and prior[-1].a == prior[-1].b,
            "no real MM0 vote before handoff")
    require(all(r.a == r.b and r.a & (1 << 29) for r in votes if r.ns > frames[0]),
            "unexpected MM0 vote since first frame")
    last = votes[-1]
    require(last.ns > frames[0] and last.source == "mdss" and last.a == RESUME,
            "missing idle panel vote")
    _, completed = receipt(rows, last, 0)
    require(completed < acks[0].published or last.ns > mark.ns,
            "panel vote overlaps handoff")
    print("F1.1 panel blank", "before" if last.ns < rel.ns else "after", "handoff",
          flush=True)
    return max(r.ns for r in rows)


def transition(rows, since, suspend):
    votes = [r for r in rows if r.ns > since and r.event == "vote" and r.addr == MM0]
    require(votes and (not suspend or len(votes) == 1), "missing or unexpected MM0 vote")
    vote = votes[0]
    expected = (ZERO, MINIMUM) if suspend else (RESUME, RESUME)
    require(vote.source == "mdss" and (vote.a, vote.b) == expected, "wrong MM0 transition")
    require(all(v.a == v.b and v.a & (1 << 29) for v in votes[1:]), "unexpected rewrite")
    delay, _ = receipt(rows, vote, int(suspend))
    print(f"MM0 t={vote.ns} {vote.a:#x}->{vote.b:#x} ack_ns={delay}", flush=True)
    return vote.ns


def run(*args):
    return subprocess.run(args, timeout=5, text=True, capture_output=True,
                          check=True).stdout.strip()


def read(name):
    return Path(name).read_text().strip()


def identify(boot):
    require(read(BOOT) == boot, "boot changed")
    require(hashlib.sha256(Path("/sys/kernel/notes").read_bytes()).hexdigest() == NOTES,
            "requires the verified lab F image")
    note = Path("/sys/module/msm/notes/.note.gnu.build-id").read_bytes()
    require(note.hex() == "040000001400000003000000474e5500" + MSM, "wrong loaded msm")
    require(read("/proc/device-tree/model").rstrip("\0") == "OnePlus 11 (salami)"
            and read("/proc/device-tree/chosen/fdt-handoff/stock-bootargs").rstrip("\0")
            == "oplusboot.prjname=22811", "wrong board")
    require(read("/sys/module/icc_bcm_voter/parameters/salami_mm_boot_floor") == "Y"
            and float(read("/proc/uptime").split()[0]) >= 140, "boot guard")
    require(run("systemctl", "is-active", "graphical.target") == "active", "no greeter")


class Greeter:
    @staticmethod
    def seat():
        return run("loginctl", "show-seat", "seat0", "-p", "ActiveSession", "--value")

    def prop(self, key):
        return run("loginctl", "show-session", self.sid, "-p", key, "--value")

    def __init__(self):
        self.sid = self.seat()
        require(self.sid, "no active session")
        self.user, self.uid = self.prop("Name"), self.prop("User")
        require(self.uid.isdecimal() and run("id", "-u", self.user) == self.uid,
                "wrong greeter uid")

    def power(self, wake=False):
        require(self.sid == self.seat() and self.prop("Class") == "greeter"
                and self.prop("Type") == "wayland" and self.prop("User") == self.uid,
                "greeter changed")
        api = "org.gnome.Mutter.DisplayConfig"
        return run("runuser", "-u", self.user, "--", "busctl", "--timeout=4",
                   f"--address=unix:path=/run/user/{self.uid}/bus",
                   "set-property" if wake else "get-property",
                   api, "/" + api.replace(".", "/"), api, "PowerSaveMode",
                   *(["i", "0"] if wake else []))


def interrupts():
    counts = []
    for name in ("msm-kms", "dsi_isr"):
        row, = [line for line in read("/proc/interrupts").splitlines()
                if "msm_mdss" in line and line.endswith(" " + name)]
        counts.append(sum(map(int, row.split(":", 1)[1].split("msm_mdss")[0].split())))
    return counts


def wait_for(predicate, seconds=6):
    end = time.monotonic() + seconds
    while not predicate():
        require(time.monotonic() < end, "display transition timed out")
        time.sleep(.1)


def window(boot, test_wake):
    identify(boot)
    panel, = Path("/sys/class/drm").glob("card*-DSI-1")
    lamp, = Path("/sys/class/backlight").glob("*/actual_brightness")
    drm = Path("/sys/kernel/debug/dri") / panel.name.split("-")[0][4:] / "state"
    greeter = Greeter()
    control = PM / "control"
    status = PM / "runtime_status"
    counter = PM / "runtime_suspended_time"

    def panel_is(on):
        return (read(panel / "dpms"), read(panel / "enabled")) == (
            ("On", "enabled") if on else ("Off", "disabled"))

    def crtc():
        return bool(re.search(r"^\s*active=1$", read(drm), re.M))

    require(greeter.power() == "i 3" and panel_is(False) and not crtc(),
            "wait for natural greeter blank")
    before = int(read(counter))
    irq = interrupts()
    start = ready(history(read(TRACE)))
    require(read(control) == "on" and read(status) == "active" and panel_is(False)
            and read(BOOT) == boot, "unexpected initial hold")
    try:
        control.write_text("auto\n")
        wait_for(lambda: read(status) == "suspended")
        low = transition(history(read(TRACE)), start, True)
        if test_wake:
            time.sleep(2)
            require(read(control) == "auto" and read(status) == "suspended"
                    and panel_is(False) and int(read(counter)) - before >= 2000
                    and greeter.power() == "i 3", "idle interrupted")
            rows = history(read(TRACE))
            require(not any(r.event == "vote" and r.addr == MM0 and r.ns > low
                            for r in rows), "MM0 changed while idle")
            greeter.power(wake=True)
        wait_for(lambda: read(status) == "active" and panel_is(True),
                 6 if test_wake else 30)
    finally:
        if read(control) != "on":
            control.write_text("on\n")
    transition(history(read(TRACE)), low, False)
    wait_for(lambda: crtc() and int(read(lamp)) > 0)
    elapsed = int(read(counter)) - before
    delta = [b - a for a, b in zip(irq, interrupts())]
    require(read(BOOT) == boot and read(control) == "on" and read(status) == "active"
            and panel_is(True) and greeter.power() == "i 0" and elapsed > 0
            and min(delta) > 0, "resume verification failed")
    print(f"PASS F1.1 suspended_ms={elapsed} kms={delta[0]} dsi={delta[1]} "
          f"brightness={read(lamp)} control=on")


def interrupted(signum, _frame):
    raise InterruptedError(signum)


if __name__ == "__main__":
    import fcntl

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("boot_id", type=uuid.UUID)
    parser.add_argument("--test-wake", action="store_true",
                        help="request one greeter wake after two seconds of confirmed idle")
    args = parser.parse_args()
    for sig in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
        signal.signal(sig, interrupted)
    with Path("/run/phb110-mdss-idle.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        window(str(args.boot_id), args.test_wake)
