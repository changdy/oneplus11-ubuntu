from pathlib import Path
import os
import shlex
import subprocess
import sys


here = Path(__file__).resolve().parent
gen = here / "generated"
candidate = gen / "candidate"
objects = here / "objects"
objects.mkdir(exist_ok=True)
base_obj, pair_obj = (Path(arg).resolve(strict=True) for arg in sys.argv[1:])
env = dict(os.environ, TMPDIR=str(gen), LC_ALL="C")


def run(*args):
    return subprocess.check_output(args, text=True, env=env)


def compile_object(name, subdir, module=False):
    cmd_path = pair_obj / subdir / f".{name}.o.cmd"
    cmd = shlex.split(cmd_path.read_text().splitlines()[0].split(":= ", 1)[1])
    assert cmd[-4:-1] == ["-c", "-o", f"{subdir}/{name}.o"]
    cmd = [arg for arg in cmd[:-4] if not arg.startswith("-Wp,-MMD,")]
    cmd.insert(1, f"-I{candidate / 'include'}")
    if module:
        cmd += ["-DMODULE", "-include", str(gen / "rpmh-module-config.h"), "-E"]
        outfile = gen / f"{name}-module-check.i"
    else:
        cmd += ["-c"]
        outfile = objects / f"{name}.o"
    cmd += ["-o", str(outfile), str(candidate / subdir / f"{name}.c")]
    subprocess.run(cmd, cwd=base_obj, env=env, check=True)
    if not module:
        assert "AArch64" in run("aarch64-linux-gnu-readelf", "-h", str(outfile))
        print(run("file", str(outfile)).strip())
    return outfile


(gen / "rpmh-module-config.h").write_text("#undef CONFIG_QCOM_RPMH\n#define CONFIG_QCOM_RPMH_MODULE 1\n")
qcom = "drivers/soc/qcom"
rsc = compile_object("rpmh-rsc", qcom)
client = compile_object("rpmh", qcom)
modular_rsc = compile_object("rpmh-rsc", qcom, module=True)
callee = "driver_deferred_probe_trigger"
assert callee in run("aarch64-linux-gnu-nm", "-u", str(rsc))
module_source = modular_rsc.read_text()
assert f"{callee}();" not in module_source
assert "salami_mm_late_probe_retry" in run("strings", str(rsc))
assert "salami_mm_late_probe_retry" not in module_source
link = gen / "rpmh-with-driver-core.o"
run("aarch64-linux-gnu-ld", "-r", "-o", str(link), str(rsc), str(client),
    str(base_obj / "drivers/base/dd.o"))
assert callee not in run("aarch64-linux-gnu-nm", "-u", str(link))
assert "__ksymtab_" + callee not in run("aarch64-linux-gnu-nm", str(link))
print("PASS existing built-in trigger resolves without an export; modular preprocessing omits the feature")
