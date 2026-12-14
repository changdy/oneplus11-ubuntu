#!/usr/bin/env bash
set -euo pipefail
[[ $# == 2 ]]
source_dir=$(dirname "$(realpath -e -- "$0")")
results=$(realpath -e -- "$1")
reference=$(realpath -e -- "$2")
compare="$source_dir/../../buffalo-l-v2-qnn-diagnostic/source/compare.py"
grep -q '^ANDROID_HTP_WINDOW_END=.* EXIT=0$' "$results/window.log"
python3 "$compare" service "$reference" "$results/htp.json"
python3 - "$compare" "$results" <<'PY'
from collections import Counter
from pathlib import Path
import runpy
import sys

helpers = runpy.run_path(sys.argv[1])
root = Path(sys.argv[2])
lines = (root / "service.log").read_text().splitlines()
assert any(line.startswith("runtime\t") and line.endswith("\tmode=htp") for line in lines)
for model, expected in {"detection": 120, "recognition": 133}.items():
    delivered = [
        line for line in lines
        if line.startswith(f"inference\t{model}\t") and line.endswith("\tdelivered=1")
    ]
    assert len(delivered) == 1, (model, delivered)
    profile = root / "profiles" / model
    assert helpers["execution_evidence"](model, profile, True), model
    counts = Counter(row["provider"] for row in helpers["rows"](profile / "assignment.tsv"))
    assert counts == {"QNNExecutionProvider": expected}, counts
    print(f"{model}: HTP assignment, ORT event and positive device timing verified")
PY
