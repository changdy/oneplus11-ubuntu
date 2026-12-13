#!/usr/bin/env python3
"""Check the CN1/MM0 order from PHB110 lab G/H/I/J/K/L/M/N/O/P captures, without device access.

A CN1 result is a batch return, not a per-command IRQ. An independent
display/PM observation is still required for a successful wake.
"""
import argparse
from pathlib import Path
import re
import runpy

base = runpy.run_path(str(Path(__file__).resolve().parents[1] / "phb110-mdss-idle.py"))
history, receipt, require = (base[key] for key in ("history", "receipt", "require"))
MM0, MM1, CN1 = 0x50030, 0x50034, 0x50020
ZERO, ACTIVE, REG = 0x40000000, 0x600001DF, 0x6000006B


def validate_register(row, value):
    require(row.event == "cn1-result" and row.addr == CN1 and row.source == "mdss"
            and (row.a, row.b, row.ret) == (value, 1, 0), "CN1 batch not confirmed")


def deferred_mm1(rows, expired=False):
    """Verify the last effective MM1 boot command and exclude newer owners."""
    markers = [r for r in rows if r.event == "mm1-defer"]
    require(len(markers) == 1, "missing or repeated MM1 deferral")
    marker = markers[0]
    mm1 = [r for r in rows if r.addr == MM1]
    if expired:
        require(marker in mm1, "invalid MM1 marker")
        late = mm1[mm1.index(marker) + 1:]
        require(len(late) == 2, "expected one MM1 withdrawal after deferral")
        zero, done = late
        require(zero.event == "irq-rr" and (zero.a, zero.b) == (ZERO, 0x10101)
                and 599_000_000_000 <= zero.published - marker.ns <= 660_000_000_000
                and zero.published <= zero.ns < done.ns and done.event == "mm1-expire"
                and (done.a, done.b) == (2, 0), "MM1 timer or completion mismatch")
        deferred_mm1(rows[:rows.index(marker)+1])
        return marker, zero
    require(len(mm1) >= 3 and mm1[-1] == marker and (marker.a, marker.b) == (2, 600)
            and 0 <= rows[-1].ns - marker.ns < 600_000_000_000,
            "wrong or expired MM1 window, or MM1 changed")
    vote, ack = mm1[-3:-1]
    require(vote.event == "vote" and vote.source == "sync"
            and (vote.a, vote.b) == (ZERO, 0x60000001)
            and ack.event == "irq-rr" and (ack.a, ack.b) == (vote.b, 0x10101)
            and vote.ns <= ack.published <= ack.ns < marker.ns, "missing real MM1 floor ACK")
    results = [r for r in rows if r.event == "result" and r.pid == vote.pid
               and vote.ns < r.ns < marker.ns]
    require(results and results[0].ns >= ack.ns and results[0].source == vote.source
            and (results[0].a, results[0].b) == (2, 2), "MM1 floor did not complete")
    return marker, ack


def baseline(rows, split=False, defer=False, expired=False):
    releases = [r for r in rows if r.event == "release"]
    require(len(releases) == 1, "missing or ambiguous handoff")
    release = releases[0]
    ready = [r for r in rows if r.event == "split-ready"]
    require(not any(r.event in ("mm0-off", "mem-result", "mm0-only", "mm0-peak") for r in rows),
            "already exercised the split path")
    require(len(ready) == int(split), "wrong split mode")
    if split:
        flag = ready[0]
        require(flag.ns > release.ns and flag.pid == release.pid and
                (flag.addr, flag.a, flag.b) == (MM0, 1, 1), "wrong readiness marker")
    require(release.ns >= 120_000_000_000 and (release.a, release.b) == (0 if defer else 2, 1)
            and not any(r.event in ("runtime-ready", "idle-begin", "cn1-block")
                        for r in rows), "wrong handoff or protected experiment")
    frames = [r.ns for r in rows if r.event == "dsi-frame" and r.addr == MM0]
    require(frames and frames[0] < release.ns, "no DSI frame before handoff")
    acks = [r for r in rows if r.event == "irq-rr" and r.addr == MM1
            and r.a == ZERO and 120_000_000_000 <= r.published <= r.ns < release.ns]
    if defer:
        marker, _ = deferred_mm1(rows, expired)
        require(split and not acks and marker.pid == release.pid
                and release.ns < marker.ns < ready[0].ns, "wrong MM1 deferral order")
    else:
        require(len(acks) == 1 and acks[0].b == 0x10101, "missing MM1 handoff ACK")
    regs = [r for r in rows if r.event == "cn1-result"]
    require(regs, "no CN1 baseline")
    last = regs[-1]
    if last.source == "sync":
        # sync_state can replace the saturated boot vote before the first
        # frame, without another MDSS callback until the first suspend.
        require(len(regs) >= 2 and regs[-2].ns < last.ns < frames[0] and
                (last.addr, last.a, last.b, last.ret) == (CN1, REG, 1, 0),
                "unexpected CN1 sync")
        validate_register(regs[-2], 0x6FFFFFFF)
        prev = rows[rows.index(regs[-2]) - 1]
        require(prev.event == "request" and prev.source == "mdss"
                and prev.pid == regs[-2].pid and prev.ns < regs[-2].ns
                and (prev.a, prev.b) == (0, 57000), "missing MDSS register demand")
    else:
        validate_register(last, REG)
    votes = [r for r in rows if r.event == "vote" and r.addr == MM0 and r.ns > frames[0]]
    require(votes and all(r.a == r.b and r.a & (1 << 29) for r in votes)
            and votes[-1].a == ACTIVE and votes[-1].source == "mdss",
            "not a first unmodified blank")
    _, done = receipt(rows, votes[-1], 0)
    cutoff = release.ns if defer else acks[0].published
    require(done < cutoff or votes[-1].ns > release.ns, "handoff overlap")
    return max(r.ns for r in rows)


def withdrawal(rows, since, split=False):
    recent = [r for r in rows if r.ns > since]
    votes = [r for r in recent if r.event == "vote" and r.addr == MM0]
    regs = [r for r in recent if r.event == "cn1-result"]
    require(len(votes) == len(regs) == 1, "expected exactly one CN1 and one MM0 release")
    reg, vote = regs[0], votes[0]
    validate_register(reg, ZERO)
    require(reg.ns < vote.ns and reg.pid == vote.pid and vote.source == "mdss",
            "CN1 did not precede MM0 on same suspend task")
    require(vote.a == vote.b == ZERO, "MM0 was retained or rewritten")
    delay, done = receipt(rows, vote, 0)
    if split:
        markers = [r for r in recent if r.event in ("mm0-off", "mem-result", "mm0-only")]
        require(len(markers) == 1, "missing or ambiguous complete withdrawal")
        off = markers[0]
        require(off.event == "mm0-off" and off.ns > done and off.pid == vote.pid
                and off.source == "mdss" and (off.addr, off.a, off.b) == (MM0, ZERO, 1),
                "wrong withdrawal marker")
        done = off.ns
    print(f"CN1 off={reg.ns} MM0 off={vote.ns} ack_ns={delay} done={done}", flush=True)
    return done


def split_resume(rows, vote, end):
    markers = [r for r in rows if r.event in ("mem-result", "mm0-only", "mm0-off")]
    require(len(markers) == 2, "expected exactly one split resume")
    mem, solo = markers
    require(mem.event == "mem-result" and mem.addr == 0x50000 and mem.a & (1 << 30)
            and mem.b == 0x60000008 and solo.event == "mm0-only"
            and (solo.addr, solo.a, solo.b) == (MM0, ACTIVE, 1)
            and mem.pid == solo.pid == vote.pid and mem.source == solo.source == "mdss"
            and vote.ns < mem.ns < solo.ns < end, "split ordering or payload")
    print(f"memory returned={mem.ns} MM0 alone={solo.ns}", flush=True)


def pulse_resume(rows, end, registers=None, terminal=None, pair=False):
    """N starts MM1 alone. O stages MM0 in the same group before MM1."""
    release, = [r for r in rows if r.event == "release"]
    first = next(r for r in rows if r.ns > end and r.event == "vote" and r.addr == MM0)
    require(not any(r.addr == MM1 and release.ns < r.ns <= first.ns for r in rows),
            "new MM1 owner before cold start")
    mem = [r for r in rows if r.ns > end and r.event == "mem-result"]
    require(len(mem) == 1 and mem[0].addr == 0x50000 and mem[0].a & (1 << 30)
            and mem[0].b == 0x60000008 and mem[0].ns > first.ns
            and mem[0].pid == first.pid and mem[0].source == "mdss", "bad memory request")
    if registers is None:
        done = next(r for r in rows if r.ns > first.ns and r.event == "result" and r.pid == first.pid)
        terminal = done.ns
    recent = [r for r in rows if first.ns < r.ns < terminal]
    events = [r for r in recent if r.addr in (MM0, MM1)]
    require(not any(r.addr == MM1 and r.ns >= terminal for r in rows), "unexpected MM1 owner")
    if pair:
        require(len(events) >= 2, "missing paired request")
        staged = events.pop(0)
        require((staged.event, staged.addr, staged.a, staged.b) == ("mm0-stage", MM0, 0x200001DF, 0)
                and staged.source == "mdss" and staged.pid == first.pid
                and mem[0].ns < staged.ns < events[0].ns, "wrong staged MM0")
        if len(events) > 1:
            require(len(events) >= 3, "missing group completion")
            issued = events.pop(1)
            require((issued.event, issued.addr, issued.a, issued.b) == ("irq-async", MM0, 0x200001DF, 0x101)
                    and events[0].ns <= issued.published <= issued.ns <= events[1].ns,
                    "missing non-tail issue record")
    require(len(events) in ((1, 3, 5) if registers is not None else (6,)), "wrong MM1 pulse event count")
    prev = mem[0]
    for i, (label, addr, word) in enumerate((("mm1-start", MM1, 0x60000001),
                                           ("mm0-only", MM0, ACTIVE), ("mm1-stop", MM1, ZERO))):
        sent = events[i * 2]
        require(sent.ns > prev.ns and sent.source == "mdss" and sent.pid == first.pid
                and (sent.event, sent.addr, sent.a, sent.b) == (label, addr, word, 1),
                "unexpected pulse request")
        if len(events) == i * 2 + 1:
            matches = re.findall(r"MM boot registers cmd=(\d+) addr=(0x\w+) data=(0x\w+) "
                                 r"msgid=(0x\w+) status=(0x\w+)", registers)
            expected = [(0, addr, word, 0x10108, 0x101)]
            if pair and i == 0:
                require("cmd-enable=0x3/0x3" in registers
                        and "MM boot requested cmd=0 addr=0x50030 data=0x200001df rr=0" in registers
                        and "MM boot requested cmd=1 addr=0x50034 data=0x60000001 rr=1" in registers,
                        "paired requests or slot enable mask missing")
                expected = [(0, MM0, 0x200001DF, 0x10008, 0x101), (1, MM1, word, 0x10108, 0x101)]
            require([tuple(int(x, 0) for x in m) for m in matches] == expected,
                    "wrong pending pulse command")
            for resource in (MM0, MM1):
                ack = [r for r in rows if r.event == "irq-rr" and r.addr == resource][-1]
                require(f"prior-ack addr={resource:#x} publish_ns={ack.published} " in registers,
                        "wrong preceding ACK")
            print(f"unacknowledged {label}={word:#x}")
            return
        ack = events[i * 2 + 1]
        require((ack.event, ack.addr, ack.a, ack.b) == ("irq-rr", addr, word, 0x10101)
                and sent.ns <= ack.published <= ack.ns, "bad pulse completion")
        prev = ack
        print(f"{label} done={ack.ns} ack_ns={ack.ns-ack.published}")


def domain_resume(rows, wake, since, registers=None):
    up = [r for r in rows if r.event == "domain-up"]
    drop = [r for r in rows if r.event == "domain-drop"]
    require(len(up) == 1 and up[0].ns < wake.ns and up[0].pid == wake.pid
            and (up[0].addr, up[0].a, up[0].b, up[0].ret) == (0, 256, 0, 0),
            "missing NOM request before MM0")
    acks = [r for r in rows if r.addr == 0x30080 and r.ns < wake.ns]
    require(acks and acks[-1].event == "irq-rr" and acks[-1].a == 4
            and acks[-1].b == 0x10101 and since < acks[-1].published
            <= acks[-1].ns < up[0].ns, "no preceding MMCX 4 completion")
    if registers is None:
        regs = [r for r in rows if r.event == "cn1-result" and r.ns > wake.ns]
        require(regs and len(drop) == 1 and drop[0].pid == wake.pid
                and (drop[0].a, drop[0].b, drop[0].ret) == (0, 0, 0)
                and regs[0].ns < drop[0].ns, "domain release missing or early")
    else:
        # The first timeout freezes history. Use the post-callback kernel message.
        require(not drop and registers.count("Salami MM0 domain NOM resume=-110 release=0") == 1
                and f"prior-ack addr=0x30080 publish_ns={acks[-1].published} " in registers,
                "unverified domain release or mismatched prior MMCX response")
    print(f"MMCX 4 ACK preceded MM0 by {wake.ns - acks[-1].ns} ns, request released")


PEAK = 0x60000BB2
AVG_PEAK = 0x60004BB2


def peak_resume(rows, vote, end, failure=False, domain=False, word=PEAK):
    markers = [r for r in rows if r.event in ("mem-result", "mm0-peak", "mm0-only")]
    require(any(r.event == "domain-up" for r in rows) == domain, "wrong domain mode")
    require([r.event for r in markers[:2]] == ["mem-result", "mm0-peak"]
            and len(markers) in (2, 3), "missing or repeated peak")
    mem, peak = markers[:2]
    require(vote.ns < mem.ns < peak.ns < end and mem.addr == 0x50000 and mem.a & (1 << 30)
            and mem.b == 0x60000008 and (peak.addr, peak.a, peak.b) == (MM0, word, 1)
            and mem.pid == peak.pid == vote.pid and mem.source == peak.source == "mdss",
            "wrong peak value or order")
    irqs = [r for r in rows if r.addr == MM0 and r.event.startswith("irq-") and r.ns < end]
    if len(markers) == 2:
        require(failure and not irqs, "peak not confirmed or restore missing")
        return None
    require(markers[2].event == "mm0-only" and len(irqs) == (1 if failure else 2),
            "wrong number of peak and restore responses")
    ack = irqs[0]
    require(ack.event == "irq-rr" and (ack.a, ack.b) == (word, 0x10101)
            and peak.ns <= ack.published <= ack.ns < markers[2].ns, "wrong peak ACK")
    split_resume(rows, vote, end if failure else irqs[1].published)
    return ack


def recovery(rows, since, split=False, domain=False, peak=False, word=PEAK):
    recent = [r for r in rows if r.ns > since]
    votes = [r for r in recent if r.event == "vote" and r.addr == MM0]
    regs = [r for r in recent if r.event == "cn1-result"]
    require(votes and regs, "no complete resume sequence")
    vote, reg = votes[0], regs[0]
    require(vote.a == vote.b == ACTIVE and vote.source == "mdss"
            and all(r.a == r.b and r.a & (1 << 29) for r in votes), "unexpected resume")
    require(vote.ns - since >= 2_000_000_000, "less than two seconds after withdrawal")
    if peak:
        first = peak_resume([r for r in recent if r.ns < reg.ns], vote, reg.ns, domain=domain, word=word)
        # Validate the second response against the original 400 MB/s vote.
        delay, done = receipt([r for r in rows if r is not first], vote, 0)
    else:
        delay, done = receipt(rows, vote, 0)
    if split and not peak:
        ack = next(r for r in recent if r.event == "irq-rr" and r.addr == MM0)
        split_resume(recent, vote, ack.published)
    validate_register(reg, REG)
    require(reg.pid == vote.pid and reg.ns > done, "CN1 restored before MM0 completion")
    if domain:
        domain_resume(recent, vote, since)
    print(f"MM0 on={vote.ns} ack_ns={delay} done={done} CN1 on={reg.ns}", flush=True)


def continuation(previous, current):
    """Join adjacent reads of MM_HISTORY. Require overlap even at wrap."""
    require(0 < len(current) <= 256 and previous, "invalid ring length")
    overlap = [r for r in current if r.ns <= previous[-1].ns]
    require(overlap and overlap == previous[-len(overlap):], "ring gap or different history")
    require(len(overlap) == min(256, len(previous)) or len(current) == 256,
            "lost rows before ring wrap")
    return previous + current[len(overlap):]


def repeat_baseline(rows, domain=False, word=PEAK):
    """A repeat is allowed only after a verified peak wake in the same boot."""
    peaks = [r for r in rows if r.event == "mm0-peak"]
    require(peaks, "no preceding peak in history")
    off = [r for r in rows if r.event == "mm0-off"]
    require(off and off[-1].ns < peaks[-1].ns, "last withdrawal was not followed by a peak")
    recovery(rows, off[-1].ns, split=True, peak=True, domain=domain, word=word)
    require(not any(r.addr == MM1 and r.ns > off[-1].ns for r in rows),
            "unexpected MM1 activity since previous wake")
    vote = [r for r in rows if r.event == "vote" and r.addr == MM0][-1]
    require(vote.ns > peaks[-1].ns and vote.source == "mdss" and vote.a == vote.b == ACTIVE,
            "wait for a fresh natural blank after the previous wake")
    receipt(rows, vote, 0)
    return rows[-1].ns


def verify_repeat(previous, before, after, domain=False, word=PEAK):
    full = continuation(previous, before)
    start = repeat_baseline(full, domain, word)
    combined = continuation(full, after)
    votes = [i for i, r in enumerate(combined) if r.ns > start and r.event == "vote"
             and r.addr == MM0]
    require(len(votes) >= 2, "missing repeated withdrawal or wake")
    end = withdrawal(combined[:votes[1]], start, True)
    recovery(combined, end, split=True, peak=True, domain=domain, word=word)
    require(not any(r.addr == MM1 and r.ns > start for r in combined), "MM1 changed")
    return combined


def before_gdsc_resume(rows, end, registers=None):
    """P pre-votes on the real path and lets MDSS revalidate after power-on."""
    release, = [r for r in rows if r.event == "release"]
    require(not any(r.addr == MM1 and r.ns > release.ns for r in rows), "MM1 changed after handoff")
    recent = [r for r in rows if r.ns > end]
    steps = [r for r in recent if r.event in ("pre-gdsc", "gdsc-on", "gdsc-resume", "pre-cancel")]
    expected = ["pre-gdsc"] if registers is not None else ["pre-gdsc", "gdsc-on", "gdsc-resume"]
    require([r.event for r in steps] == expected, "missing, repeated or failed GDSC sequence")
    pre = steps[0]
    votes = [r for r in recent if r.event == "vote" and r.addr == MM0]
    require(votes and (pre.a, pre.b) == (0, 400000) and pre.ns < votes[0].ns
            and all((r.addr, r.source, r.pid) == (0, "other", votes[0].pid) for r in steps),
            "unexpected pre-vote task or value")
    if registers is not None:
        previous = [r for r in rows if r.addr == MM1 and r.event == "irq-rr"][-1]
        require(previous.a == ZERO and f"prior-ack addr=0x50034 publish_ns={previous.published} " in registers
                and not any(r.event == "cn1-result" for r in recent), "unconfirmed pre-power timeout")
        return
    _, on, done = steps
    regs = [r for r in recent if r.event == "cn1-result"]
    require(regs and (on.a, on.b, done.a, done.b) == (1, 1, 0, 0)
            and regs[0].ns < done.ns, "missing OFF to ON transition or callback")
    pair = [r for r in votes if r.ns < regs[0].ns]
    require(len(pair) == 2 and all(r.source == "mdss" and r.pid == pre.pid and
            r.a == r.b == ACTIVE for r in pair), "expected real pre-power and driver votes")
    _, first = receipt(rows, pair[0], 0)
    _, second = receipt(rows, pair[1], 0)
    require(first < on.ns < pair[1].ns and second < regs[0].ns, "unexpected power/ICC ordering")
    print(f"pre-power ACK done={first} GDSC on={on.ns} recheck done={second} driver done={done.ns}")


def verify(before, after, split=False, domain=False, peak=False, word=PEAK, defer=False, expired=False, pulse=False, pair=False, early=False):
    start = baseline(before, split, defer, expired)
    require(before == after[:len(before)], "history lost or different boot")
    votes = [i for i, r in enumerate(after) if r.ns > start and r.event == "vote"
             and r.addr == MM0]
    require(len(votes) >= 2, "missing withdrawal or wake")
    end = withdrawal(after[:votes[1]], start, split)
    if defer:
        deferred_mm1(after, expired)
    require(any(r.event == "mm1-start" for r in after) == pulse, "wrong MM1 pulse mode")
    if pulse:
        pulse_resume(after, end, pair=pair)
    require(any(r.event == "pre-gdsc" for r in after) == early, "wrong early power mode")
    if early:
        before_gdsc_resume(after, end)
    recovery(after, end, split, domain, peak, word)


def verify_timeout(before, snapshot, registers, split=False, domain=False, peak=False, word=PEAK, defer=False, expired=False, pulse=False, pair=False, early=False):
    """Require a completed withdrawal followed by the expected missing MM0 or MM1 response."""
    header, columns, *lines = snapshot.splitlines()
    require(header == f"frozen=1 count={len(lines)}" and lines, "not a frozen capture")
    # Apply the normal fail-closed parser to the successful prefix only.
    terminal = lines.pop().split()
    require(len(terminal) == 9 and terminal[2:] ==
            ["mdss", "result", "0x0", "0x1", "0x0", "-110", "0"],
            "expected an unmodified MM0 resume timeout")
    rows = history("\n".join([f"frozen=0 count={len(lines)}", columns, *lines]))
    require(before == rows[:len(before)], "lost prefix or different boot")
    start = baseline(before, split, defer, expired)
    votes = [i for i, r in enumerate(rows) if r.ns > start and r.event == "vote"
             and r.addr == MM0]
    require(len(votes) == 2, "expected one withdrawal and one resume")
    end = withdrawal(rows[:votes[1]], start, split)
    wake = rows[votes[1]]
    require(wake.a == wake.b == ACTIVE and wake.source == "mdss"
            and wake.pid == int(terminal[1]) and wake.ns - end >= 2_000_000_000
            and int(terminal[0]) > wake.ns, "wrong resume request")
    require(any(r.event == "pre-gdsc" for r in rows) == early, "wrong early power mode")
    if early:
        before_gdsc_resume(rows, end, registers)
    if defer:
        _, ack1 = deferred_mm1(rows, expired)
        require(f"prior-ack addr=0x50034 publish_ns={ack1.published} " in registers,
                "MM1 snapshot does not match last verified completion")
    require(any(r.event == "mm1-start" for r in rows) == pulse, "wrong MM1 pulse mode")
    if pulse:
        pulse_resume(rows, end, registers, int(terminal[0]), pair)
        print(f"REPRODUCED {'O' if pair else 'N'} timeout idle_ns={wake.ns-end} wait_ns={int(terminal[0])-wake.ns} ret=-110")
        return
    prior = None
    if peak:
        prior = peak_resume([r for r in rows if r.ns > end], wake, int(terminal[0]), True, domain, word)
    else:
        require(not any(r.addr == MM0 and r.event.startswith("irq-")
                        for r in rows[votes[1]:]), "unexpected MM0 IRQ")
    matches = re.findall(r"MM boot registers cmd=(\d+) addr=(0x\w+) data=(0x\w+) "
                         r"msgid=(0x\w+) status=(0x\w+)", registers)
    cmds = [tuple(int(x, 0) for x in fields) for fields in matches]
    if split:
        if not peak:
            split_resume([r for r in rows if r.ns > end], wake, int(terminal[0]))
        expected = word if peak and not prior else ACTIVE
        require(cmds == [(0, MM0, expected, 0x10108, 0x101)], "not a solo MM0 timeout")
        print(f"unacknowledged MM0={expected:#x}")
    else:
        require([r[0] for r in cmds] == list(range(5))
                and [r[1] for r in cmds] == [0x50000, 0x50008, 0x50004, MM0, 0x50068]
                and cmds[3][2] == ACTIVE, "unexpected timeout payload")
        require([r[3] for r in cmds] == [0x10108, 0x10008, 0x10108, 0x10108, 0x10108]
                and [r[4] for r in cmds] == [0x10101, 0x101, 0x10101, 0x101, 0x10101],
                "unexpected response bits")
    ack = prior or next(r for r in rows if r.ns > start and r.addr == MM0 and r.event == "irq-rr")
    require(f"prior-ack addr=0x50030 publish_ns={ack.published} " in registers,
            "register log not linked to the preceding MM0 completion")
    if domain:
        domain_resume([r for r in rows if r.ns > end], wake, end, registers)
    print(f"REPRODUCED MM0 timeout idle_ns={wake.ns - end} "
          f"wait_ns={int(terminal[0]) - wake.ns} ret=-110")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--split", action="store_true", help="require H markers and solo MM0")
    parser.add_argument("--domain", action="store_true", help="require I domain sequence, with --peak for K")
    parser.add_argument("--peak", action="store_true", help="require J peak then normal vote, with --domain for K")
    mm1 = parser.add_mutually_exclusive_group()
    mm1.add_argument("--before-gdsc", action="store_true", help="P data request before domain power-on")
    mm1.add_argument("--pair", action="store_true", help="O grouped MM0+MM1 with separate MM0 confirmation")
    mm1.add_argument("--pulse-mm1", action="store_true", help="N short MM1 request only during wake")
    mm1.add_argument("--expired-mm1", action="store_true", help="M control after automatic MM1 release")
    mm1.add_argument("--defer-mm1", action="store_true", help="M delayed MM1 release with H wake")
    parser.add_argument("--average", action="store_true", help="require L peak with X=1")
    parser.add_argument("--expect-timeout", type=Path, metavar="REGISTERS",
                        help="verify a failed wake against its RPMh register dump")
    args = parser.parse_args()
    before = history(args.before.read_text())
    if args.average and (args.domain or args.peak):
        parser.error("--average selects L alone")
    defer = args.defer_mm1 or args.expired_mm1
    pulse = args.pulse_mm1 or args.pair
    if (defer or pulse or args.before_gdsc) and (args.domain or args.peak or args.average):
        parser.error("select M, N, O or P alone")
    peak = args.peak or args.average
    word = AVG_PEAK if args.average else PEAK
    split = args.split or args.domain or peak or defer or pulse or args.before_gdsc
    if args.expect_timeout:
        verify_timeout(before, args.after.read_text(), args.expect_timeout.read_text(),
                       split, args.domain, peak, word, defer, args.expired_mm1, pulse, args.pair, args.before_gdsc)
    else:
        verify(before, history(args.after.read_text()), split, args.domain, peak, word, defer, args.expired_mm1, pulse, args.pair, args.before_gdsc)
        print("PASS CN1/MM0 batch order and full MM0 withdrawal/reacquisition")
