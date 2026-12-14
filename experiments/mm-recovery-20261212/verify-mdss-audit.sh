#!/usr/bin/env bash
set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
scratch=$(cat "$here/isolated-source.txt")
for state in restored held; do
    dir=$scratch/mdss-$state
    mkdir -p "$dir"
    python3 - "$scratch" "$dir" "$state" <<'PY'
from pathlib import Path
import re, sys
scratch, dest = map(Path, sys.argv[1:3])
held = sys.argv[3] == "held"
mdss = scratch / ("src" if held else "field-source") / "drivers/gpu/drm/msm/msm_mdss.c"
dsi = scratch / "src/drivers/gpu/drm/msm/dsi/dsi_host.c"
text = mdss.read_text()
lines = text.splitlines()
start = next(i for i, line in enumerate(lines) if line.startswith("#define MDSS_HW_VER"))
contents = [f"#define HELD {int(held)}", chr(10).join(lines[start:start + 4])]
functions = [
    (mdss, "static int msm_mdss_enable"),
    (dsi, "static const struct msm_dsi_cfg_handler *" + chr(10) + "dsi_get_config"),
]
for path, signature in functions:
    function = re.search(rf"^{re.escape(signature)}\([^;{{}}]*?\)\n\{{.*?^\}}\n",
                         path.read_text(), re.M | re.S)[0]
    contents.append(function)
(dest / "mdss-under-test.h").write_text("\n".join(contents))
PY
    aarch64-linux-gnu-gcc -static -std=gnu11 -O2 -Wall -Wextra -Werror \
        -Wno-unused-parameter -Wno-sign-compare -I "$dir" "$here/mdss-audit.c" -o "$dir/mdss-audit"
    timeout 10s qemu-aarch64-static "$dir/mdss-audit"
done
