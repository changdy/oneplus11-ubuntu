import csv
from pathlib import Path
import sys
import tempfile

from compare import TASKS, execution_evidence, hardware_events

if not __debug__ or len(sys.argv) != 3:
    raise SystemExit("Usage: python3 test-evidence.py FULL_NCHW_RESULTS CPU_RESULTS")
prior, cpu = map(Path, sys.argv[1:])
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
