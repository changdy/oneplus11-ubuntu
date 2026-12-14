from pathlib import Path
import os
import shutil
import subprocess
import sys


here = Path(__file__).resolve().parent
out = here / "generated"
base = Path(sys.argv[1])
upper = Path(sys.argv[2])
patch = here / "salami-rpmh-mm-late-probe-retry.patch"
files = (
    "drivers/base/base.h", "include/linux/device/driver.h",
    "drivers/soc/qcom/rpmh-rsc.c", "drivers/soc/qcom/rpmh-internal.h",
)

for name in (*files, "drivers/base/dd.c", "drivers/soc/qcom/rpmh.c",
             "include/soc/qcom/rpmh.h"):
    for tree in ("baseline", "candidate"):
        dest = out / tree / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        source = upper / name if (upper / name).is_file() else base / name
        shutil.copyfile(source, dest)

env = dict(os.environ, GIT_CEILING_DIRECTORIES=str(out))
for options in (["--check", "--whitespace=error"], []):
    subprocess.run(["git", "apply", *options, str(patch)],
                   cwd=out / "candidate", env=env, check=True)
print("PASS clean incremental application against mm-pair-b inputs")
