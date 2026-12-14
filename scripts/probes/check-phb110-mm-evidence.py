#!/usr/bin/env python3
"""Recheck the saved PHB110 G through P captures and emit a shareable TSV.

The table describes recorded APPS commands, not physical clock/power states.
first_addr and first_word refer to the first MM0/MM1 command requiring
a response during wake. O stages an additional MM0 without this flag.
A timeout is a verified counterexample, never a successful display result.
"""
import argparse
import contextlib
import hashlib
import io
from pathlib import Path
import re
import runpy
from uuid import UUID

cycle = runpy.run_path(str(Path(__file__).with_name("check-phb110-mm0-cycle.py")))
require, history = cycle["require"], cycle["history"]

# label, directory, minimum seconds, expected missing command (0 if successful)
CASES = (
    ("G", "G", 2, 0x600001DF),
    ("H", "series-H1/H", 2, 0x600001DF),
    ("I", "series-I1/I", 2, 0x600001DF),
    ("J", "series-J1/J", 2, 0),
    ("J", "accept-J/r1", 2, 0),
    ("J", "accept-J/r2", 15, 0),
    ("J", "accept-J/r3", 60, 0x60000BB2),
    ("K", "series-K1/K", 60, 0x60000BB2),
    ("L", "series-L1/L", 60, 0x60004BB2),
    ("M", "series-M1/M", 60, 0),
    ("M", "accept-M/r1", 2, 0),
    ("M", "accept-M/r2", 15, 0),
    ("M", "accept-M/r3", 60, 0),
    ("M", "accept-M/r4", 300, 0),
    ("M", "expire-M/M", 60, 0x600001DF),
    ("N", "series-N1/N", 60, 0x60000001),
    ("O", "series-O1/O", 60, 0x60000001),
    # P1 never reached the test window. P2 used the same image.
    ("P", "series-P2/P", 60, 0x600001DF),
)


def read(d, name):
    return (d / name).read_text(encoding="utf-8").strip()


def check_idle(d, ident, minimum, after, zero, wake):
    """Match the long-window samples to this boot, after zero ACK and before wake."""
    samples = ("start", "end") if minimum == 300 else ("mid",)
    last = zero.ns
    for sample in samples:
        panel, sep, trace = read(d, f"idle-{sample}.log").partition("\nfrozen=")
        lines = panel.splitlines()
        require(sep and lines[0] == ident and lines[:2] == read(d, "initial.log").splitlines()[:2],
                "different idle boot or kernel")
        require("dpms=Off enabled=disabled" in lines[2] and "control=auto pm=suspended" in lines[2],
                "display not suspended")
        uptime = re.match(r"up=(\d+)\.(\d\d) ", lines[2])
        require(uptime, "no idle uptime")
        ns = int("".join(uptime.groups())) * 10_000_000
        require(last < ns < wake.ns, "idle sample out of order")
        last = ns
        rows = history("frozen=" + trace)
        require(after[:len(rows)] == rows and zero in rows and wake not in rows,
                "mismatched idle command history")
        for pattern in (r"mdss_gdsc\s+off-0\s+0", r"mmcx\s+on\s+0",
                        r"    ae00000\.display-subsystem\s+suspended\s+0\s+SW",
                        r"    ae01000\.display-controller\s+suspended\s+0\s+SW",
                        r"qhs_display_cfg@1600000\.interconnect\s+0\s+0"):
            require(re.search("^" + pattern + "$", panel, re.M), "unexpected idle state " + pattern)
        nodes = re.findall(r"^(\S+)@1780000\.interconnect\s+(\d+)\s+(\d+)$", panel, re.M)
        names = {name for name, _, _ in nodes}
        require(len(nodes) == len(names) == 13 and {"qnm_mdp", "qns_mem_noc_hf", "qnm_video"} <= names
                and all(avg == peak == "0" for _, avg, peak in nodes), "unexpected MMSS bandwidth")


def check_pre_power_failure(d, ident, wake, failure):
    """Correlate P's controller dump, requesting task and post-timeout state."""
    stack = read(d, "stack.log")
    heading, sep, frames = stack.partition("Call trace:")
    require(sep and re.search(rf"rpmh_write_batch\+.*phoc/{wake.pid}$", heading, re.M),
            "wrong task for pre-power timeout")
    regs = [line for line in failure.splitlines() if "MM boot registers " in line]
    require(len(regs) == 1 and regs[0] in heading.splitlines(), "different controller dump")
    for name in ("rpmh_write_batch", "qcom_icc_bcm_voter_commit", "icc_set_bw",
                 "salami_mm0_before_gdsc", "genpd_runtime_resume"):
        _, found, frames = frames.partition(" " + name + "+")
        require(found, "missing or disordered pre-power frame " + name)
    status = read(d, "late-status.log").splitlines()
    require(len(status) >= 3 and status[0] == ident and status[:2] == read(d, "initial.log").splitlines()[:2]
            and "control=on pm=suspended" in status[2], "unexpected post-timeout display state")
    require(re.search(r"^mdss_gdsc\s+off-\d+\s+0$", read(d, "after-domains.log"), re.M),
            "display power domain not off after pre-power timeout")


def check(root, label, location, minimum, pending):
    d = root / location
    ident = str(UUID(read(d, "boot-id")))
    require(ident == read(d, "boot-id"), "bad boot identifier")
    before = history(read(d, "before.log"))
    raw = read(d, "after.log")
    mode = dict(split=label != "G", domain=label in "IK", peak=label in "JKL",
                word=cycle["AVG_PEAK"] if label == "L" else cycle["PEAK"],
                defer=label == "M", expired=location == "expire-M/M",
                pulse=label in "NO", pair=label == "O", early=label == "P")
    with contextlib.redirect_stdout(io.StringIO()):
        if pending:
            failure = read(d, "failure.log")
            cycle["verify_timeout"](before, raw, failure, **mode)
            addr = cycle["MM1"] if label in "NO" else cycle["MM0"]
            require(f"addr={addr:#x} data={pending:#x} msgid=0x10108 status=0x101" in failure
                    and not (d / "passed").exists(), "wrong missing completion")
            lines = raw.splitlines()[1:-1]
            after = history(f"frozen=0 count={len(lines)-1}\n" + "\n".join(lines))
            verdict = "timeout"
        else:
            after = history(raw)
            cycle["verify"](before, after, **mode)
            require(ident == read(d, "passed") and read(d, "before-errors.log") == read(d, "after-errors.log"),
                    "missing success or new wake error")
            match = re.search(rf"^PASS {label} suspended_ms=(\d+) kms=(\d+) dsi=(\d+) brightness=(\d+) control=on$",
                              read(d, "unit.log"), re.M)
            require(match and min(map(int, match.groups())) > 0 and int(match[1]) >= minimum * 1000,
                    "missing display counters")
            require("dpms=On enabled=enabled" in read(d, "health.log"), "no display after wake")
            verdict = "resumed"
    recent = after[len(before):]
    off, wake = [r for r in recent if r.addr == cycle["MM0"] and r.event == "vote"][:2]
    zero = next(r for r in recent if r.ns > off.ns and r.addr == cycle["MM0"] and r.event == "irq-rr")
    require(wake.ns - zero.ns >= minimum * 1_000_000_000, "short withdrawal")
    if minimum >= 60:
        check_idle(d, ident, minimum, after, zero, wake)
    if mode["early"] and pending:
        check_pre_power_failure(d, ident, wake, failure)
    mm1 = [r for r in after if r.ns < wake.ns and r.addr == cycle["MM1"] and r.event == "irq-rr"][-1]
    require(mm1.b == 0x10101 and mm1.a == (0x60000001 if mode["defer"] and not mode["expired"]
                                         else cycle["ZERO"]), "wrong MM1 at wake")
    memory = next((r for r in recent if r.event == "mem-result"), None)
    command = next((r for r in recent if r.event in ("mm0-only", "mm0-peak", "mm1-start")), wake)
    require(not pending or command.a == pending, "unexpected first request")
    digest = hashlib.sha256((d / "after.log").read_bytes()).hexdigest()
    return (label, ident[:8], location, str(wake.ns - zero.ns), hex(mm1.a), hex(memory.a) if memory else "-",
            hex(command.addr), hex(command.a), verdict, digest)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("root", type=Path)
    root = ap.parse_args().root
    rows = [check(root, *case) for case in CASES]
    require(len({r[1] for r in rows}) == len(rows), "duplicate captures")
    print("lab", "boot", "directory", "zero_irq_to_vote_ns", "last_MM1", "SH0",
          "first_addr", "first_word", "wake", "after_sha256", sep="\t")
    for row in rows:
        print(*row, sep="\t")


if __name__ == "__main__":
    main()
