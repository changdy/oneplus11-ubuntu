#!/usr/bin/env python3
"""Audit saved PHB110 J through P windows in boot order. No SSH, reboot or device writes.

Pass each trial directory as SECONDS=DIR. Use --series for a first boot and
three or four consecutive reboots followed by an installed-kernel return.
A single sample can also be audited without --series. Panel content and battery
drain are outside the scope of these system observations.
"""
import argparse
import contextlib
import io
from pathlib import Path
import re
import runpy
from uuid import UUID

cycle = runpy.run_path(str(Path(__file__).with_name("check-phb110-mm0-cycle.py")))
require = cycle["require"]
BOOT = "329c80a105c10ecb04589eafc0c92187b4304a1c80defb64785a3538b0f725bf"
NOTES = "a3c61c46aa3cb2f53b86e3d94bc7ccf5ea7cb33f1c679446da87adbd6a5c51c8"
K_BOOT = "1f76556790cabfb8be7143ba928c773843af01e63e4c94f0a9134cd04de7d575"
K_NOTES = "32cc9d6cedd030ae93c4dfe260fe80db5a8e5e548fa47ffaa8dd3787798b758e"
L_BOOT = "1c2a621ecdb3d70c98a1134938ed8182e510b329715831baf9888157acc48d0c"
L_NOTES = "8f7849fd3f5e42a9b5e6e378e2cdec3344791edd3b2852c0380215f297c43a27"
M_BOOT = "912417d0309172c766b3d6207a5d63d3ee671b290b7a18b67488ccc27354f797"
M_NOTES = "f5e8a2d461b59a24aced524006ef45996234a09c447a540a105e0d9d7d7e20f1"
N_BOOT = "73a404803baf3e3d6e0cfa63fea4f0f3a256aa294e14069205a027dbfb7904c8"
N_NOTES = "818e34f8510e6b407e95bbc8946ca7a99e90decd209d54389389710aaaf8e5bf"
O_BOOT = "c35aed45cbf1cb03f6d8d047b06e4b0731c1d1c9d231e519dfb3fd8057464beb"
O_NOTES = "aa24137eb199e11a0f0c440ff1265ba5c749c484824147aab2bc7ec31a6acbf4"
P_BOOT = "1e130b9e5ca0b454bddb177bcbd310fe1c3f1f31a42d3f0cf5347b13aa16f5cd"
P_NOTES = "1e3104e7447df7232c1412e873e614a6de5fdd8ba01d1849eeb8e616772ce171"
ON = r"dpms=On enabled=enabled light=[1-9]\d* control=on pm=active class=greeter greetd=active phoc=1 phrog=1"
OFF = "dpms=Off enabled=disabled"


def read(directory, name):
    return (directory / name).read_text(encoding="utf-8").strip()


def boot_id(directory, name="boot-id"):
    raw = read(directory, name)
    require(raw == str(UUID(raw)), "invalid boot ID")
    return raw


def audit(d, seconds, expected, repeats=(), domain=False, average=False, defer=False, expired=False,
          pulse=False, pair=False, early=False):
    label, boot, notes = ("K", K_BOOT, K_NOTES) if domain else ("J", BOOT, NOTES)
    if average:
        label, boot, notes = "L", L_BOOT, L_NOTES
    if defer:
        label, boot, notes = "M", M_BOOT, M_NOTES
    if early:
        label, boot, notes = "P", P_BOOT, P_NOTES
    elif pair:
        label, boot, notes = "O", O_BOOT, O_NOTES
        pulse = True
    elif pulse:
        label, boot, notes = "N", N_BOOT, N_NOTES
    word = cycle["AVG_PEAK"] if average else cycle["PEAK"]
    result_pattern = rf"^PASS {label} suspended_ms=(\d+) kms=(\d+) dsi=(\d+) brightness=(\d+) control=on$"
    ident = boot_id(d)
    require(ident != boot_id(d, "original-id") and ident == read(d, "passed"), "boot changed or incomplete")
    require(read(d, "boot-attempt") == boot, "unexpected temporary boot digest")
    for fname in ("pre-readback.log", "readback.log"):
        require(read(d, fname).splitlines() == expected, f"changed readback in {fname}")
    displays = read(d, "display.log")
    initial, health = read(d, "initial.log"), read(d, "health.log")
    require(re.search(ON, displays) and all(row.split()[1] == ident[:8] for row in displays.splitlines()),
            "initial display not confirmed")
    for snapshot in (initial, health):
        require(snapshot.splitlines()[0] == ident and snapshot.splitlines()[1].split()[0] == notes,
                "mismatched kernel or session")
    require(OFF in initial and "control=on pm=active class=greeter" in initial,
            "no natural blank under hold")
    require(re.search(ON, health) and "readonly_ufs_probe=65536 bytes" in health and
            "'failed_units': []" in health and "'dstate_threads': []" in health, "post-wake health")
    report = read(d, "postcheck.log")
    require(all(item in report for item in ("PASS COS15 831 boot_a", "PASS module hashes and Iris v3",
                "PASS installed and runtime Iris files", "PASS MDSS held, no stall signatures")), "postcheck")
    for stage in ("boot", "before", "after"):
        require(read(d, stage + "-alerts.log") == "clear", f"critical alert at {stage}")
    require(read(d, "before-errors.log") == read(d, "after-errors.log"), "new wake errors")
    differences = sorted(set(read(d, "boot-errors.log").splitlines()) -
                         set(read(d, "prev-errors.log").splitlines()))
    results = re.findall(result_pattern,
                         read(d, "unit.log"), re.M)
    require(len(results) == 1, "missing or repeated PM result")
    duration, kms, dsi, light = map(int, results[0])
    require(duration >= seconds * 1000 and min(kms, dsi, light) > 0, "PM duration or counters")
    before, after = (cycle["history"](read(d, name + ".log")) for name in ("before", "after"))
    with contextlib.redirect_stdout(io.StringIO()):
        cycle["verify"](before, after, split=True, peak=not (defer or pulse or early), domain=domain,
                        word=word, defer=defer, expired=expired, pulse=pulse, pair=pair, early=early)
    recent = after[len(before):]
    off, = [r for r in recent if r.event == "mm0-off"]
    vote = next(r for r in recent if r.event == "vote" and r.addr == cycle["MM0"] and r.ns > off.ns)
    acks = [r for r in recent if r.event == "irq-rr" and r.addr == cycle["MM0"] and r.ns > vote.ns]
    if pulse:
        ack2 = acks[0]
        up, down = [r for r in recent if r.event == "irq-rr" and r.addr == cycle["MM1"]]
        first = f"MM1_pulse={(down.ns-up.published)/1e3:.3f}us"
    elif defer:
        ack2 = acks[0]
        first = "MM1=withdrawn" if expired else "MM1=deferred"
    else:
        ack1, ack2 = acks[:2]
        name = "pre_gdsc_ack" if early else "peak_ack"
        first = f"{name}={(ack1.ns-ack1.published)/1e3:.3f}us"
    require(vote.ns - off.ns >= seconds * 1_000_000_000, "short withdrawal")
    cutoff = ("mm1-expire" if expired else "mm1-defer") if defer else "release"
    release = next(r.ns for r in before if r.event == cutoff)
    if not pulse:
        require(not any(r.addr == cycle["MM1"] and release < r.ns <= ack2.ns for r in after),
                "MM1 changed between handoff and wake")
    print(f"{ident[:8]} suspended={duration}ms zero={(vote.ns-off.ns)/1e9:.3f}s "
          f"{first} "
          f"steady_ack={(ack2.ns-ack2.published)/1e3:.3f}us KMS={kms} DSI={dsi} light={light}")
    if (d / "gpu-recheck.log").exists():
        print("  GPU service needed a separate recovery during startup")
    for delta in differences:
        print("  boot log difference against preceding system", delta)
    for index, minimum in enumerate(repeats, 1):
        trial = d / f"again-{index}"
        require(read(trial, "passed") == ident, "repeat boot changed")
        pre, post = (cycle["history"](read(trial, key + ".log")) for key in ("before", "after"))
        with contextlib.redirect_stdout(io.StringIO()):
            after = cycle["verify_repeat"](after, pre, post, domain=domain, word=word)
        off = [r for r in after if r.event == "mm0-off"][-1]
        peak = [r for r in after if r.event == "mm0-peak"][-1]
        vote = next(r for r in after if r.event == "vote" and r.addr == cycle["MM0"] and r.ns > off.ns)
        a, b = [r for r in after if r.event == "irq-rr" and r.addr == cycle["MM0"]
                and r.ns > peak.ns][:2]
        require(vote.ns - off.ns >= minimum * 1_000_000_000, "short repeat")
        initial, health = read(trial, "initial.log"), read(trial, "health.log")
        require(OFF in initial and re.search(ON, health) and "readonly_ufs_probe=65536 bytes" in health
                and "'failed_units': []" in health and "'dstate_threads': []" in health, "repeat health")
        for state in (initial, health):
            require(state.splitlines()[0] == ident and state.splitlines()[1].split()[0] == notes,
                    "mismatched repeat session")
        require(read(d, "after-errors.log") == read(trial, "before-errors.log")
                == read(trial, "after-errors.log"), "new repeat errors")
        require(read(trial, "before-alerts.log") == read(trial, "after-alerts.log") == "clear",
                "kernel alert in repeat")
        result, = re.findall(result_pattern,
                             read(trial, "unit.log"), re.M)
        duration, kms, dsi, light = map(int, result)
        require(duration >= minimum * 1000 and min(kms, dsi, light) > 0, "bad repeat counters")
        print(f"  repeat {index} suspended={duration}ms zero={(vote.ns-off.ns)/1e9:.3f}s "
              f"peak_ack={(a.ns-a.published)/1e3:.3f}us "
              f"steady_ack={(b.ns-b.published)/1e3:.3f}us KMS={kms} DSI={dsi} light={light}")
    return ident


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--before-gdsc", action="store_true", help="verify P pre-power ACK and driver revalidation")
    mode.add_argument("--pair", action="store_true", help="verify O image, VCD 4 group, MM0 confirmation and MM1 release")
    mode.add_argument("--pulse-mm1", action="store_true", help="verify N image and all three ACKs")
    mode.add_argument("--defer-mm1", action="store_true", help="verify M image and no newer MM1 owner")
    mode.add_argument("--expired-mm1", action="store_true", help="verify M after the deferred zero completed")
    mode.add_argument("--average", action="store_true", help="verify L image and transient X=1")
    mode.add_argument("--domain", action="store_true", help="verify K image and domain sequence instead of J")
    ap.add_argument("--series", action="store_true")
    ap.add_argument("--repeat", type=int, action="append", default=[], metavar="SECONDS",
                    help="additional wake in again-N on the last boot, repeatable")
    ap.add_argument("samples", nargs="+", metavar="SECONDS=DIR")
    args = ap.parse_args()
    defer = args.defer_mm1 or args.expired_mm1
    require(not ((defer or args.pulse_mm1 or args.pair or args.before_gdsc) and args.repeat),
            "repeat mode requires a peak experiment")
    trials = [(int(sec), Path(name)) for sec, name in (s.split("=", 1) for s in args.samples)]
    if args.series:
        require(len(trials) in (4, 5), "expected initial boot plus three or four restarts")
    expected = read(trials[0][1], "pre-readback.log").splitlines()
    require(len(expected) == 16 and len(set(expected)) == 16, "bad preflight digest set")
    last = boot_id(trials[0][1], "original-id")
    seen = {last}
    require(all(sec >= 2 for sec in args.repeat), "invalid repeat duration")
    for i, (seconds, d) in enumerate(trials):
        require(seconds >= 2, "invalid duration")
        if args.series:
            require(boot_id(d, "original-id") == last, "nonconsecutive boots")
        last = audit(d, seconds, expected, args.repeat if i == len(trials)-1 else (),
                     domain=args.domain, average=args.average, defer=defer, expired=args.expired_mm1,
                     pulse=args.pulse_mm1, pair=args.pair, early=args.before_gdsc)
        require(last not in seen, "reused boot")
        seen.add(last)
    if args.series:
        back = trials[-1][1] / "return"
        restored = boot_id(back)
        require(boot_id(back, "original-id") == last and restored not in seen
                and read(back, "passed") == restored and re.search(ON, read(back, "display.log")),
                "normal return to installed system not confirmed")
        report = read(back, "installed.log")
        require(restored in report and "readonly_ufs_probe=65536 bytes" in report
                and all(row in report.splitlines() for row in expected), "restored readback")
        print("PASS consecutive series, installed return", restored[:8])
    print("PASS system observations only. No visual confirmation.")


if __name__ == "__main__":
    main()
