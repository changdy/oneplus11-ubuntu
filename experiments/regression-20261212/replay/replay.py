#!/usr/bin/env python3
"""Replay field TCS snapshots through the packaged mm-pair-b ARM64 functions."""

import argparse
import csv
from decimal import Decimal
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
from uuid import UUID


HERE = Path(__file__).resolve().parent
BUILD = HERE.parents[1]
STACK = BUILD / "rpmh-boot-pack-20261212/verify-stack.py"
ARTIFACTS = STACK.parent / "mm-pair-b-artifacts"
TSV = HERE.parent / "timing/slots.tsv"
FIELD_LOG = re.compile(
    r"^\d+,\d+,(\d+),[^;]*;.*?\bTCS=(\d+) cmd=(\d+) "
    r"addr=(0x[0-9a-f]+) msgid=(0x[0-9a-f]+) status=(0x[0-9a-f]+)\s*$"
)
SLOT_SIZE = 5


def need(condition, message):
    if not condition:
        raise ValueError(message)


def generate_snapshots(tsv, header):
    # Check every TSV row against its original field log before passing it to C.
    with tsv.open(encoding="utf-8-sig", newline="") as stream:
        reader = csv.DictReader(stream, delimiter="\t")
        required = ["boot", "time_s", "tcs", "cmd", "addr", "msgid", "status", "source"]
        need(reader.fieldnames == required, "unexpected field TSV columns")
        rows = list(reader)
    need(rows and len(rows) % SLOT_SIZE == 0, "TSV must contain complete five-command slots")
    logs = {}
    seen = set()
    scenarios = []
    for first in range(0, len(rows), SLOT_SIZE):
        frame = rows[first:first + SLOT_SIZE]
        boot = frame[0]["boot"]
        need(str(UUID(boot)) == boot, "expected full boot UUID")
        slot = int(frame[0]["tcs"])
        start = frame[0]["time_s"]
        need(slot == 0, "field inputs must use observed TCS 0")
        need((boot, start, slot) not in seen, f"duplicate snapshot {boot}:{start}")
        seen.add((boot, start, slot))
        words = []
        for index, row in enumerate(frame):
            address, msgid, status = (int(row[key], 16) for key in ("addr", "msgid", "status"))
            need(row["boot"] == boot and int(row["tcs"]) == slot and int(row["cmd"]) == index,
                 f"out-of-order command {row['source']}")
            source_name, lineno = row["source"].rsplit("#L", 1)
            source = (BUILD / source_name).resolve(strict=True)
            need(source.is_relative_to(BUILD) and int(lineno) > 0, f"invalid field source {row['source']}")
            if source not in logs:
                logs[source] = source.read_text(encoding="utf-8", errors="replace").splitlines()
            rec = FIELD_LOG.fullmatch(logs[source][int(lineno) - 1])
            need(rec is not None, f"unrecognized field log line {row['source']}")
            timestamp, raw_slot, raw_cmd = map(int, rec.groups()[:3])
            need(Decimal(row["time_s"]) * 1_000_000 == timestamp
                 and (raw_slot, raw_cmd) == (slot, index)
                 and (address, msgid, status) == tuple(int(value, 16) for value in rec.groups()[3:]),
                 f"TSV differs from field log {row['source']}")
            words.append((address, msgid, status))
        addresses = [word[0] for word in words]
        need(addresses[:3] == [0x50000, 0x50008, 0x50004] and addresses[3] in (0x50030, 0x50034)
             and addresses[4] == 0x50068, f"unexpected slot address order {boot}:{start}")
        print(f"FIELD boot={boot} first_cmd_s={start} tcs={slot}: "
              + " ".join(f"{addr:#x}/{msg:#x}/{status:#x}" for addr, msg, status in words)
              + " CMD_DATA=unknown", flush=True)
        words_c = ", ".join("{ " + ", ".join(hex(value) for value in word) + " }" for word in words)
        scenarios.append(f"\t{{ {json.dumps(boot)}, {json.dumps(start)}, {slot}, {{ {words_c} }} }},")
    header.write_text("static const struct field_snapshot field_snapshots[] = {\n" +
                      "\n".join(scenarios) + "\n};\n")
    print(f"FIELD rows_verified={len(rows)} slots={len(scenarios)} tsv_sha256="
          + hashlib.sha256(tsv.read_bytes()).hexdigest(), flush=True)


def prepare_stack(scratch):
    # The existing verification script has no import guard. Reuse its exact
    # preparation functions with this run's directory in place of its final block.
    main_block = '\nwith TemporaryDirectory(prefix="salami-stack-", dir="/tmp") as folder:\n    verify(Path(folder))\n'
    source = STACK.read_text()
    need(source.endswith(main_block), "verify-stack.py entry point changed")
    namespace = {"__file__": str(STACK)}
    saved_argv = sys.argv
    try:
        sys.argv = [str(STACK), str(ARTIFACTS)]
        exec(compile(source.removesuffix(main_block), str(STACK), "exec"), namespace)
        namespace["verify"](scratch)
    finally:
        sys.argv = saved_argv
    return namespace


def run_field_fixture(scratch, stack):
    # The second upstream fixture uses a different header. Regenerate the
    # first, user-space-only unit test with the installed rollback stubs.
    subprocess.run([sys.executable, stack['diag'] / 'guard-observe-fixture.py',
                    scratch / 'src', scratch, stack['guard'] / 'fault-injection.c'],
                   check=True)
    fixture = (scratch / "guard-observe-test.c").read_text()
    once = stack["once"]
    fixture = once(fixture, '#include "rpmh-under-test.h"',
                   '#include "rpmh-under-test.h"\n#include "samples.h"')
    fixture = once(fixture, "\tsubmitted++;\n\tfor (int j", "\tsubmitted++;\n"
                   "\tif (sample && submitted == 1) { sample_status(drv, slot); return; }\n\tfor (int j")
    fixture = once(fixture, "const struct tcs_cmd vote[] = {",
                   "if (sample) return sample_constraints(path);\n\tconst struct tcs_cmd vote[] = {")
    fixture = once(fixture, "int main(void)\n{",
                   '#include "samples-test.h"\nint main(void)\n{')
    fixture = once(fixture, "\tdiagnostic_retired_slot();\n\treturn 0;",
                   "\tdiagnostic_retired_slot();\n\ttest_samples();\n\treturn 0;")
    for name in ("samples.h", "samples-test.h"):
        (scratch / name).write_bytes((HERE / name).read_bytes())
    (scratch / "field-replay.c").write_text(fixture)
    stack["test"](scratch, "field-replay")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--slots", type=Path, default=TSV, help="field slot TSV with original log references")
    args = parser.parse_args()
    patch = ARTIFACTS / "candidate-full-source.patch"
    print(f"SOURCE candidate-full-source.patch sha256={hashlib.sha256(patch.read_bytes()).hexdigest()}", flush=True)
    # Outside the project, so git apply sees the scratch tree as its root.
    with TemporaryDirectory(prefix="salami-unit-", dir="/tmp") as directory:
        scratch = Path(directory)
        generate_snapshots(args.slots, scratch / "field-input.h")
        stack = prepare_stack(scratch)
        run_field_fixture(scratch, stack)


if __name__ == "__main__":
    main()
