"""PHB110 read-only running image classification. Run only over the paired link."""
import hashlib
from pathlib import Path
import sys
import uuid

notes = {
    "07fb51531d69b648977993ff4773580f2023714751915d3470815920404f65d3": "stock",
    "1d044ae6b83a67887dce2f98d26bdddb2f65be1acc581b48fa1b5e3c6812a4f2": "mm-pair-a",
    "02b8590818e0cca0743cf510b581907519ab9e792b414c8235d57c55c05361d3": "mm-pair-b",
    "09f81ec836c49c14572f99248517cafa3aee23a95b5d0c80e2e5b233761f4e3f": "mm-pair-c",
    "6390823fe5d2bb1915a908c6d047e6ffd7681d90077f4626d61e6dc6ee36e907": "mm-pair-d",
}
pair = {"msm":"bbda602bf2c83ac7fa671e0fb73bb048d856bb47","qcom_iris":"f0c1abadf105880c86b6f8813c4bc38fd5aefa31"}
ref = {"msm":"d2d0eec4289212eeb42776763c2501ab6138fee0","qcom_iris":"43fa93b6dabc318ebbe6bd7aedb79b1548ed4072"}
required = "ufs_qcom.salami_no_clk_scaling=1 ufs_qcom.salami_no_clk_gating=1 ufs_qcom.salami_no_runtime_pm=1 qcom_rpmh.salami_mm_stall_guard=1 salami_rpmh_mm_diag=1".split()
base = "rdinit=/init loglevel=7 panic=10 oops=panic msm.separate_gpu_kms=1".split()
prefix = bytes.fromhex("040000001400000003000000474e5500")

def check(label, prior, root=Path("/")):
    def contents(rel):
        return (root / rel).read_bytes()
    def read(rel):
        return contents(rel).decode().strip()
    boot = uuid.UUID(read("proc/sys/kernel/random/boot_id"))
    if boot == uuid.UUID(prior):
        raise ValueError("Boot ID unchanged")
    if contents("sys/firmware/devicetree/base/model").rstrip(b"\0") != b"OnePlus 11 (salami)":
        raise ValueError("Wrong model")
    info = contents("sys/kernel/notes")
    h = hashlib.sha256(info).hexdigest()
    running = notes.get(h, "unknown")
    print("boot="+str(boot), "kernel="+running, "notes_sha256="+h, "build_id="+(info[16:36].hex() if info.startswith(prefix) else "unknown"),flush=True)
    if running != label or label not in ("stock","mm-pair-b","mm-pair-c","mm-pair-d"):
        raise ValueError("Wrong, retired or unknown kernel")
    trial = label != "stock"
    retry = ["qcom_rpmh.salami_mm_late_probe_retry=1"] if label in ("mm-pair-c","mm-pair-d") else []
    if label == "mm-pair-d":
        retry.append("icc_bcm_voter.salami_mm_boot_floor=1")
    if read("proc/cmdline").split() != base + (required if trial else []) + retry:
        raise ValueError("Unexpected command line")
    mounts = [v.split() for v in read("proc/self/mounts").splitlines()]
    for name, expected in (pair if trial else ref).items():
        p = "sys/module/"+name+"/notes/.note.gnu.build-id"
        note = contents(p)
        if not note.startswith(prefix) or note[16:36].hex()!=expected:
            raise ValueError("Wrong loaded "+name)
        print("loaded", name, expected)
        target = "/usr/lib/modules/7.3.5-salami-phosh-adsp-rpmh-trial/kernel/drivers/" + (
            "gpu/drm/msm/msm.ko" if name=="msm" else "media/platform/qcom/iris/qcom-iris.ko")
        views = [row for row in mounts if row[1] == target]
        if (trial and (len(views)!=1 or views[0][2]!="tmpfs" or "ro" not in views[0][3].split(","))) or (not trial and views):
            raise ValueError("Unexpected module mount "+name)
    if trial:
        for flag in required[:-1]+retry:
            module, param = flag[:-2].split(".")
            if read("sys/module/"+module+"/parameters/"+param) != "Y":
                raise ValueError("Not enabled "+param)
    print("PASS running kernel, command line, loaded modules and mount state agree",flush=True)

if __name__=="__main__":
    check(*sys.argv[1:])
