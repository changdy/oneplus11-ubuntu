#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
here=$(cd -- "$(dirname -- "$0")" && pwd)
scratch=$(cat "$here/isolated-source.txt")
for mode in baseline corrected; do
    dest=$scratch/$mode
    mkdir -p "$dest"
    python3 - "$scratch/src" "$dest" "$mode" <<'PY'
from pathlib import Path
import re
import subprocess
import sys

src, dest = (Path(arg) for arg in sys.argv[1:3])
mode = sys.argv[3]
files = [
    ("drivers/media/platform/qcom/iris/iris_resources.c", "iris_set_icc_bw iris_unset_icc_bw"),
    ("drivers/media/platform/qcom/iris/iris_vpu_common.c", "iris_vpu_power_on"),
    ("drivers/media/platform/qcom/iris/iris_core.c", "iris_wait_for_system_response iris_core_init"),
    ("drivers/gpu/drm/msm/adreno/a6xx_gmu.c", "a6xx_gmu_set_initial_bw a6xx_gmu_resume"),
    ("drivers/usb/dwc3/dwc3-qcom.c", "dwc3_qcom_interconnect_enable dwc3_qcom_resume dwc3_qcom_runtime_resume"),
]

resources = (src / files[0][0]).read_text()
threshold = next(line for line in resources.splitlines() if line.startswith("#define BW_THRESHOLD"))
parts = [f"#define CANDIDATE {int(mode == 'corrected')}", threshold]
for file, names in files:
    source = (subprocess.check_output(["git", "-C", src, "show", f"HEAD:{file}"], text=True)
              if mode == "baseline" else (src / file).read_text())
    for name in names.split():
        match = re.search(rf"^[^\s#/][^\n;]*\b{name}\([^;{{}}]*?\)\n\{{.*?^\}}\n",
                          source, re.M | re.S)
        if match is None:
            raise ValueError(name)
        parts.append(match.group())
(dest / "recovery-under-test.h").write_text("\n".join(parts))
PY
    aarch64-linux-gnu-gcc -static -std=gnu11 -O2 -Wall -Wextra -Werror \
        -Wno-unused-variable -Wno-unused-function -Wno-unused-parameter -Wno-sign-compare \
        -I "$dest" "$here/fault-injection.c" -o "$dest/fault-injection"
    file "$dest/fault-injection"
    timeout 10s qemu-aarch64-static "$dest/fault-injection"
done
