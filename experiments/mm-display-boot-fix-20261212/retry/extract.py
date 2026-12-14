from pathlib import Path
import re


out = Path(__file__).resolve().parent / "generated"
candidate = out / "candidate"
baseline = out / "baseline"
dd = (candidate / "drivers/base/dd.c").read_text()
rsc = (candidate / "drivers/soc/qcom/rpmh-rsc.c").read_text()
old_rsc = (baseline / "drivers/soc/qcom/rpmh-rsc.c").read_text()


def definitions(source, names):
    for name in names.split():
        match = re.search(rf"^[^\s#/][^\n;]*\b{name}\([^;{{}}]*?\)\n\{{.*?^\}}\n",
                          source, re.M | re.S)
        if not match:
            raise ValueError(name)
        yield match[0]


assert dd == (baseline / "drivers/base/dd.c").read_text()
core = list(definitions(dd, """
    __device_set_deferred_probe_reason deferred_probe_work_func driver_deferred_probe_add
    driver_deferred_probe_trigger driver_probe_device
"""))
core.insert(2, "static DECLARE_WORK(deferred_probe_work, deferred_probe_work_func);\n")
candidate_irq = list(definitions(rsc, """
    get_req_from_tcs salami_mm_guard_enabled salami_mm_retry_probe_work salami_mm_late_ack
    salami_mm_take_probe_retry salami_mm_queue_probe_retry tcs_tx_done
    salami_find_unacked_mm rpmh_rsc_batch_timeout
"""))
candidate_irq.insert(3, "static DECLARE_WORK(salami_mm_probe_work, salami_mm_retry_probe_work);\n")
macros = re.findall(r"^#define (?:CMD_MSGID_RESP_REQ|CMD_STATUS_ISSUED|CMD_STATUS_COMPL|"
                    r"SALAMI_MM_PROBE_RETRY_LIMIT)\s+[^\n]+", rsc, re.M)
assert len(macros) == 4
for guard in ("salami_find_unacked_mm", "rpmh_rsc_batch_timeout"):
    assert list(definitions(rsc, guard)) == list(definitions(old_rsc, guard))
old_irq, = definitions(old_rsc, "tcs_tx_done")
(out / "under-test.h").write_text("\n".join(macros + core + candidate_irq + [
    re.sub(r"\btcs_tx_done\b", "baseline_tcs_tx_done", old_irq),
]))
