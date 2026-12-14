from difflib import unified_diff
from pathlib import Path
import hashlib
import os
import subprocess
import sys
from tempfile import TemporaryDirectory


here = Path(__file__).resolve().parent
previous = here.parent / "salami-rpmh-mm-late-probe-retry.patch"
baseline = Path(sys.argv[1]) if len(sys.argv) > 1 else here.parent / "generated/baseline"
assert hashlib.sha256(previous.read_bytes()).hexdigest() == (
    "edda32616f9f1929758b5dfa8e74703bd77c3f458e42b6f96715c7ef77652947"
)

base_h = "drivers/base/base.h"
private_h = "drivers/base/deferred-probe.h"
driver_h = "include/linux/device/driver.h"
rsc = "drivers/soc/qcom/rpmh-rsc.c"
internal = "drivers/soc/qcom/rpmh-internal.h"
original_files = (base_h, driver_h, rsc, internal, "drivers/base/dd.c")


def replace_once(source, old, new):
    assert source.count(old) == 1, old
    return source.replace(old, new)


def apply(tree, patch):
    env = dict(os.environ, GIT_CEILING_DIRECTORIES=str(here))
    for options in (["--check", "--whitespace=error"], []):
        subprocess.run(["git", "apply", *options, str(patch)], cwd=tree, env=env, check=True)


def populate(tree):
    for file in original_files:
        dest = tree / file
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes((baseline / file).read_bytes())


def verify(checked, private):
    populate(checked)
    populate(private)
    apply(checked, previous)

    variants = {
        base_h: replace_once((checked / base_h).read_text(), "#include <linux/notifier.h>\n",
                             '#include <linux/notifier.h>\n\n#include "deferred-probe.h"\n'),
        private_h: """/* SPDX-License-Identifier: GPL-2.0 */
#ifndef _DRIVERS_BASE_DEFERRED_PROBE_H
#define _DRIVERS_BASE_DEFERRED_PROBE_H

/* This driver-core entry point is sleepable and is not exported. */
void driver_deferred_probe_trigger(void);

#endif /* _DRIVERS_BASE_DEFERRED_PROBE_H */
""",
        rsc: replace_once(replace_once((checked / rsc).read_text(), "#include <linux/device/driver.h>\n", ""),
                          '#include "rpmh-internal.h"\n',
                          '#include "../../base/deferred-probe.h"\n#include "rpmh-internal.h"\n'),
        internal: (checked / internal).read_text(),
    }

    lines = []
    for file, content in variants.items():
        source = baseline / file
        lines.append(f"diff --git a/{file} b/{file}\n")
        if not source.is_file():
            lines.append("new file mode 100644\n")
        initial = source.read_text().splitlines(keepends=True) if source.is_file() else []
        lines += unified_diff(initial, content.splitlines(keepends=True),
                              f"a/{file}" if source.is_file() else "/dev/null", f"b/{file}")
    patch = here / "fix.patch"
    assert patch.read_bytes() == "".join(lines).encode()
    apply(private, patch)

    assert (private / driver_h).read_bytes() == (baseline / driver_h).read_bytes()
    assert (private / "drivers/base/dd.c").read_bytes() == (baseline / "drivers/base/dd.c").read_bytes()
    assert (private / internal).read_bytes() == (checked / internal).read_bytes()
    assert replace_once((private / rsc).read_text(), '#include "../../base/deferred-probe.h"\n', "") == (
        replace_once((checked / rsc).read_text(), "#include <linux/device/driver.h>\n", "")
    )
    assert replace_once((private / base_h).read_text(), '\n#include "deferred-probe.h"\n', "") == (
        (checked / base_h).read_text()
    )
    assert (private / private_h).read_text().count("void driver_deferred_probe_trigger(void);") == 1
    print("PASS mm-pair-b delta applies cleanly; public driver.h and driver-core logic are unchanged")
    print("PASS RSC differs from edda3261 only in includes; internal data and retry logic are identical")
    print(hashlib.sha256(patch.read_bytes()).hexdigest(), " fix.patch")


with TemporaryDirectory(dir=here) as scratch:
    scratch = Path(scratch)
    verify(scratch / "edda", scratch / "private")
