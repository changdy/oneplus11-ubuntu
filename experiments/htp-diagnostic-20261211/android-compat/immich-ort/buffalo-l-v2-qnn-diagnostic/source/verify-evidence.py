import csv
from pathlib import Path
import sys
import tempfile

sys.path.insert(0, str(Path.cwd()))
from compare import TASKS, QNN, execution_evidence, hardware_events

base = Path("../..").resolve()
prior = base / "live-usb-20261211-200358/results"
cpu = base / "buffalo-l-v2-offline-verified"
for task in TASKS:
    source = prior / task
    print(f"--- {task} recorded hardware recheck ---")
    assert execution_evidence(task, source, True)
    assert not execution_evidence(task, cpu / f"cpu-{task}", True)
    assert execution_evidence(task, cpu / f"cpu-{task}", False)

    with (source / "qnn.csv").open(newline="") as stream:
        csv_rows = csv.DictReader(stream)
        entries = list(csv_rows)
        fields = csv_rows.fieldnames
    with tempfile.TemporaryDirectory() as var:
        target = Path(var) / "qnn.csv"
        variants = {
            "zero execute": ("Message", "EXECUTE", 0, (0, 3)),
            "zero accelerator": ("Event Identifier", "Accelerator (execute) time", 0, (3, 0)),
            "nan accelerator": ("Event Identifier", "Accelerator (execute) time", "NaN", (3, 0)),
        }
        for name, (field, needle, value, expected) in variants.items():
            with target.open("w", newline="") as stream:
                writer = csv.DictWriter(stream, fields)
                writer.writeheader()
                writer.writerows([{**row, "Time": value} if row[field] == needle else row for row in entries])
            execute, device = hardware_events(target.parent)
            assert (execute, len(device)) == expected
            print(f"{task} {name}: execute={execute} device={len(device)}")

with tempfile.TemporaryDirectory() as var:
    import subprocess
    for task in TASKS:
        fname = f"buffalo-l-v2-bionic-probe/payload/{task}.u8"
        subprocess.run(["tar", "-xzf", str(base / "buffalo-l-v2-bionic-probe.tgz"), "-C", var, fname], check=True)
        raw = (Path(var) / fname).read_bytes()
        assert raw[::3] == raw[1::3] == raw[2::3]
        print(f"{task}: {len(raw)//3} pixels, all three channels byte-identical")
