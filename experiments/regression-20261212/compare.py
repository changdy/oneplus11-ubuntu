"""Compare the post-module-change journal baseline and the authenticated relay runs."""
from collections import defaultdict
from pathlib import Path
import re
import uuid

here = Path(__file__).resolve().parent
build = here.parent
coord = build / "coordination-20261211"
first = build / "ufs-installed-guard-20261211/live-20261212-1505"
second = build / "rpmh-boot-pack-20261212/live-mm-ram-b-20261212-1524"
logs = sorted(p for p in coord.glob("*live*/relay-*.log") if p.stem in {
    "relay-collect", "relay-after-owner-restart", "relay-attended-recovery",
    "relay-usb-reopen-204720", "relay-recovery"})
logs += [first / "relay-collect.log", second / "relay-collect.log", second / "relay-recovery.log"]
events = defaultdict(dict)
transitions = {}
for path in logs:
    boot = None
    for lineno, line in enumerate(path.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
        if line.startswith("# verified boot "):
            prior, boot = boot, str(uuid.UUID(line.split()[-1]))
            if prior and prior != boot:
                transitions[prior[:8], boot[:8]] = str(path.relative_to(build).as_posix()) + "#L" + str(lineno)
        match = re.match(r"^\d+,(\d+),(\d+),[^;]*;(.*)", line)
        if boot and match:
            seq, at, message = match.groups()
            events[boot].setdefault(int(seq), (int(at) / 1e6, message, path, lineno))

def ref(event):
    return event[2].relative_to(build).as_posix() + "#L" + str(event[3])

def first_event(stream, pattern):
    return next((e for e in stream if re.search(pattern, e[1])), None)

def when(event):
    return f"{event[0]:.3f}" if event else "-"

def pending_mm(message):
    hit = re.search(r"TCS=\d+ cmd=\d+ addr=(0x5003[04]) msgid=(0x\w+) status=(0x\w+)", message)
    if hit:
        addr, request, status = [int(x, 16) for x in hit.groups()]
        if request & 256 and status & 256 and not status & 65536:
            return "MM0" if addr == 0x50030 else "MM1"

journal = {}
for line in (here / "historical-journal.tsv").read_text().splitlines():
    boot, data = line.split(" ", 1)
    journal[boot[:8]] = data
early = []
for k in list(journal)[list(journal).index("7f047473"):list(journal).index("2c0eb663") + 1]:
    data = journal[k]
    assert "trial#4@" in data
    early.append((k, int("amc_fail@" in data), int("display@" in data)))

labels = {
    "2c0eb663": "before", "63cb06b4": "nat-ram", "5bddc079": "return",
    "64f86e9c": "recovery", "529170e8": "voice-ram", "811bd40d": "return",
    "a76a0f29": "recovery", "da28b7ec": "ims-ram", "f3b60b0d": "return",
    "6512b0c5": "recovery", "4641e390": "recovery", "85d9dee9": "ufs2-ram",
    "5e535033": "recovery", "fddbbc0b": "ufs3-ram", "d44e66c6": "return",
    "48def3a6": "ufs3-writable", "fa18f153": "recovery", "9d491ee6": "mm-ram",
    "c96c317f": "return", "623c5e52": "recovery", "0f697ecb": "recovery",
}
assert set(labels) == {b[:8] for b in events}
table = ["boot\trole\tfirst_display_s\tfirst_amc_error_s\tpending\tproducer\tfirst_affected_record\twarning_task\twarning_record"]
results = {}
for k, label in labels.items():
    boot, = [b for b in events if b.startswith(k)]
    stream = [v for _, v in sorted(events[boot].items())]
    error = first_event(stream, r"Error sending AMC RPMH requests \(-110\)")
    dp = first_event(stream, r"display-on command sent")
    mm = next((e for e in stream if pending_mm(e[1])), None)
    producer = first_event(stream, r"(?:mdss_runtime_resume|iris_set_icc_bw)\+")
    warning = first_event(stream, r"WARNING: drivers/soc/qcom/rpmh\.c:.*CPU#\d+: ")
    task = warning[1].split(": ")[-1].rsplit("/", 1)[0] if warning else "-"
    caller = "-" if producer is None else ("MDSS" if "mdss_runtime_resume" in producer[1] else "Iris")
    if label in {"return", "before", "recovery"}:
        version = first_event(stream, "Linux version")
        assert (version and "#4 SMP PREEMPT Thu Dec 10" in version[1]) or "trial#4@" in journal.get(k, "")
    results[k] = [when(dp), when(error), pending_mm(mm[1]) if mm else "-", caller]
    source = mm or error or dp
    table.append("\t".join([boot, label, *results[k], ref(source) if source else "-",
                            task, ref(warning) if warning else "-"]))
(here / "rounds.tsv").write_text("\n".join(table) + "\n")
print("Post-replacement, pre-task journal:", len(early), "with display-on:", sum(x[2] for x in early),
      "with AMC error:", sum(x[1] for x in early))
print("MM1 timeout callers:", [(row[:8], row.split("\t")[7]) for row in table if "\tMM1\t" in row])
previous = None
for current, role in labels.items():
    if role == "return":
        assert previous and labels[previous].endswith("-ram")
        print(labels[previous], previous, "->", current, *results[current], transitions[previous, current])
    previous = current
for group in ["return", "recovery", "trial"]:
    subset = [results[k] for k, role in labels.items() if role == group or
              (group == "trial" and role not in {"return", "recovery", "before"})]
    print(group, "MM stalls", sum(x[2] != "-" for x in subset), "/", len(subset))
