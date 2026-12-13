#!/usr/bin/env python3
"""Replay the D timeout or E success through D, E and optionally F, G, H, I, J, K, L, M, N, O on ARM64.
Only the MM part of each active batch is reproduced. Responses are injected.
"""
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
lab = runpy.run_path(str(HERE / "test-phb110-lab.py"))

HARNESS = r"""
static unsigned int changes, calls;
static void vote(unsigned long long ns, const char *owner, unsigned int which,
                 unsigned int raw, unsigned int sent, int result) {
    /* Use equivalent X/Y inputs, not inferred original per-client requests. */
    bcms[0]->aux_data.width=32;
    bcms[0]->aux_data.unit=1000;
    nodes[which].sum_avg[0]=2*((raw>>14)&0x3fff);
    nodes[which].max_peak[0]=raw&0x3fff;
    jiffies=ns*HZ/1000000000ULL;
    mm_source=owner;
    mm_owner=current;
    active_result=result;
    unsigned int start=mm_next, seen=0;
    assert(submit(1U<<which)==result && last_count==1 && last_active[0].wait);
    assert(last_active[0].addr==salami_mm_addrs[which]);
    for (unsigned i=start; i!=mm_next; i=(i+1)%MM_HISTORY) {
        if (strcmp(mm_events[i].what,"vote")) continue;
        assert(mm_events[i].a==raw && mm_events[i].b==last_active[0].data);
        ++seen;
    }
    assert(seen==1);
    if (last_active[0].data!=sent) {
        printf("difference at %llu ns MM%u: %08x -> %08x\n",ns,which,sent,last_active[0].data);
        assert(!which && raw==0x40000000 && ns>120000000000ULL);
        assert(sent==(FIELD_E ? 0x60004001 : 0x40000000));
        assert(last_active[0].data==(FIELD_E ? 0x40000000 : 0x60004001));
        ++changes;
    }
    ++calls;
}
int main(void) {
    reset(true);
    salami_mm_start();
    voter.mm_floor_deadline = 120*HZ;
__EVENTS__
    if (FIELD_E) {
        assert(!mm_frozen && !late_count && mm0_wire==0x624a83be);
    } else {
        assert(mm_frozen && late_count==1 && late[0].data==0x600001df);
    }
#ifdef LAB_E
    assert(changes==!FIELD_E && scheduled==1);
#elif defined(LAB_M)
    assert(changes==FIELD_E && scheduled==1 && voter.mm1_deferred);
    puts("MM1 release deferred. Vote counts exclude release work.");
#elif defined(LAB_F)
    assert(changes==!FIELD_E && !scheduled);
#else
    assert(changes==FIELD_E && !scheduled);
#endif
    printf("PASS %u votes, %u differences. %s\n",calls,changes,
           FIELD_E ? "Injected success." : "Forced timeout propagated.");
    return 0;
}
"""


def events(path):
    rows = path.read_text().splitlines()
    field_e = rows[0] == "frozen=0 count=207"
    assert field_e or rows[0] == "frozen=1 count=177"
    assert len(rows) == (209 if field_e else 179)
    events = []
    for line in rows[2:]:
        ns, _, source, op, addr, a, b, rc, pub = line.split()
        events.append((int(ns), source, op, int(addr, 0), int(a, 0), int(b, 0), int(rc), int(pub)))
    assert all(a[0] <= b[0] for a, b in zip(events, events[1:]))
    steps = []
    for i, (ns, owner, op, addr, raw, sent, _, _) in enumerate(events):
        if op == "release":
            assert raw == 2 and sent == 1
            steps.append("""jiffies=voter.mm_floor_deadline; release_floor();
#ifdef LAB_M
assert(mm1_wire==0x60000001 && voter.mm1_deferred);
#else
assert(mm1_wire==0x40000000);
#endif""")
        elif op == "dsi-frame":
            steps.append("salami_mm_frame_done(); assert(salami_mm_handed_off());")
        elif op == "vote":
            assert owner in {"mdss", "sync", "client", "other", "iris"}
            idx = (0x50030, 0x50034).index(addr)
            end = next(j for j in range(i+1, len(events)) if events[j][2] == "result")
            result = events[end][6]
            assert events[end][4] == 1 << idx
            responses = [r for r in events[i+1:end] if r[2] == "irq-rr" and r[3] == addr]
            if result:
                assert not responses and result == -110 and end == len(events)-1
            else:
                assert len(responses) == 1 and responses[0][4:6] == (sent, 0x10101)
            steps.append(f'vote({ns}ULL,"{owner}",{idx},{raw}U,{sent}U,{result});')
    assert len(steps) == (46 if field_e else 41)
    return f"#define FIELD_E {int(field_e)}\n" + HARNESS.replace("__EVENTS__", "\n".join(steps))


def replay(td, name, contents, label):
    preamble = contents.split("static int regression(void)")[0]
    lab["run"](td, name, preamble + harness, label)


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Assertions required")
    kernel, d, e, history, *extra = map(Path, sys.argv[1:])
    assert len(extra) <= 11
    harness = events(history)
    lab["test_voter"].__globals__["run"] = replay
    for label, pkg in zip("DEFGHIJKLMNOP", (d, e, *extra)):
        assert (pkg / f"lab-{label}/boot.img").is_file()
        print(label, flush=True)
        subprocess.run(["sha256sum", "--strict", "--quiet", "-c", "SHA256SUMS"], cwd=pkg, check=True)
        with tempfile.TemporaryDirectory() as tmp:
            lab["test_voter"](Path(tmp), kernel, pkg, label)
