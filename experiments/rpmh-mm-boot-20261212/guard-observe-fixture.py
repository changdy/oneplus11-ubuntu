#!/usr/bin/env python3
"""Run the existing guard fixture with the stacked diagnostic enabled in new cases."""

from pathlib import Path
import re
import sys

src, scratch, fixture = map(Path, sys.argv[1:])
soc = src / "drivers/soc/qcom"
rsc = (soc / "rpmh-rsc.c").read_text()
guarded = (scratch / "rpmh-rsc.c").read_text()
client = (soc / "rpmh.c").read_text()
assert client == (scratch / "rpmh.c").read_text()


def extract(source, name):
    match = re.search(
        rf"^[^\s#/][^\n;]*\b{name}\([^;{{}}]*?\)\n\{{.*?^\}}\n",
        source,
        re.M | re.S,
    )
    if not match:
        raise ValueError(f"Unable to extract {name}")
    return match.group()


for name in """
    __tcs_set_trigger enable_tcs_irq __tcs_buffer_write check_for_req_inflight
    find_free_tcs batch_overlaps_stalled salami_mm_guard_enabled rpmh_rsc_batch_stalled
    salami_find_unacked_mm claim_tcs_for_req report_tcs_wait
""".split():
    assert extract(rsc, name) == extract(guarded, name), name
print("PASS guard predicates, claim handling, trigger programming and RPMh client unchanged")

helper_start = rsc.index("/* Observe active multimedia votes")
helper_end = rsc.index("/**\n * __tcs_set_trigger", helper_start)
helper = rsc[helper_start:helper_end]
assert "writel" not in helper and "write_tcs" not in helper
rsc_functions = [extract(rsc, name) for name in "get_tcs_for_msg get_req_from_tcs".split()]
rsc_functions += [helper]
rsc_functions += [
    extract(rsc, name)
    for name in """
    __tcs_set_trigger enable_tcs_irq tcs_tx_done __tcs_buffer_write
    check_for_req_inflight find_free_tcs batch_overlaps_stalled salami_mm_guard_enabled
    rpmh_rsc_batch_stalled salami_find_unacked_mm rpmh_rsc_batch_timeout
    claim_tcs_for_req rpmh_rsc_send_data
    """.split()
]
client_functions = [
    extract(client, name)
    for name in """
    get_rpmh_ctrlr rpmh_put_req rpmh_tx_done __fill_rpmh_msg rpmh_alloc_req
    rpmh_write_batch_active
    """.split()
]
icc = extract((src / "drivers/interconnect/core.c").read_text(), "icc_set_bw")
rsc_macros = re.findall(
    r"^#define (?:TCS_WAIT_REPORT_MS|TCS_CLAIM_TIMEOUT_MS|TCS_AMC_MODE_ENABLE|"
    r"TCS_AMC_MODE_TRIGGER|CMD_STATUS_ISSUED|CMD_STATUS_COMPL|CMD_MSGID_LEN|"
    r"CMD_MSGID_WRITE|CMD_MSGID_RESP_REQ)\s+[^\n]+", rsc, re.M
)
assert len(rsc_macros) == 9
client_macros = re.findall(r"^#define (?:RPMH_TIMEOUT_MS|ctrlr_to_drv)[^\n]+", client, re.M)
assert len(client_macros) == 2
(scratch / "rpmh-under-test.h").write_text("\n".join(
    rsc_macros + client_macros + client_functions[:-1] + rsc_functions + client_functions[-1:] + [icc]
))


def replace(text, old, new):
    assert text.count(old) == 1, old
    return text.replace(old, new)


s = fixture.read_text()
s = replace(s, "#include <stdbool.h>", "#include <stdarg.h>\n#include <stdbool.h>")
s = replace(s, "RSC_DRV_CONTROL, RSC_DRV_CMD_ENABLE", "RSC_DRV_CONTROL, RSC_DRV_STATUS, RSC_DRV_CMD_ENABLE")
s = replace(s, "typedef uint32_t u32;", "typedef uint32_t u32;\ntypedef unsigned long long u64;")
s = replace(s, "struct rsc_drv {\n", """struct rsc_drv {
	struct mm_boot_diag *mm_boot;
	const char *name;
	int id;
""")
s = replace(s, '#include "rpmh-under-test.h"', r'''
#define __ro_after_init
#define __init
#define early_param(name, fn) static int (* const setup)(char *) = fn
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x, v) ((x) = (v))
#define GFP_KERNEL 0

static bool salami = true;
static const struct { const char *comm; } task = { "fixture" }, *current = &task;
#define task_pid_nr(task) ((void)(task), 42)

static char diag_log[16384];
static u64 clock_ns;

static u64 ktime_get_ns(void) { return ++clock_ns; }

static int kstrtobool(const char *value, bool *result)
{
	if (!value || (strcmp(value, "1") && strcmp(value, "0")))
		return -EINVAL;
	*result = !strcmp(value, "1");
	return 0;
}

static bool of_machine_is_compatible(const char *compatible)
{
	assert(!strcmp(compatible, "oneplus,salami"));
	return salami;
}

static void *devm_kzalloc(struct device *dev, size_t size, int flag)
{
	return calloc(1, size);
}

#define MMCX 0x30080

static u32 cmd_db_read_addr(const char *resource)
{
	if (!strcmp(resource, "MM0"))
		return MM0;
	if (!strcmp(resource, "MM1"))
		return MM1;
	assert(!strcmp(resource, "mmcx.lvl"));
	return MMCX;
}

static void log_line(const struct device *dev, const char *fmt, ...)
{
	va_list args;
	size_t used = strlen(diag_log);
	int written;

	assert(!controller.lock);
	va_start(args, fmt);
	written = vsnprintf(diag_log + used, sizeof(diag_log) - used, fmt, args);
	va_end(args);
	assert(written > 0 && (size_t)written < sizeof(diag_log) - used);
}
#define dev_info log_line
#define dev_warn log_line

#include "rpmh-under-test.h"
'''.lstrip())
s = replace(s, "int main(void)\n{", r'''
static void prepare_diagnostic(void)
{
	controller.name = "apps_rsc";
	controller.id = 2;
	diag_log[0] = 0;

	assert(!setup("0"));
	mm_boot_probe(&controller);
	assert(!controller.mm_boot && !*diag_log);
	assert(!setup("1"));
	salami = false;
	mm_boot_probe(&controller);
	assert(!controller.mm_boot);
	salami = true;
	controller.id = 1;
	mm_boot_probe(&controller);
	assert(!controller.mm_boot);
	controller.id = 2;
	mm_boot_probe(&controller);
	assert(controller.mm_boot && strstr(diag_log, "MM boot diagnostic enabled"));
}

static void finish_diagnostic(void)
{
	assert(!live);
	free(controller.mm_boot);
	controller.mm_boot = NULL;
}

static void compare_diagnostic(u32 addr)
{
	const struct tcs_cmd successful = { .addr = addr, .data = 0x60000001, .wait = true };
	struct tcs_cmd rail = { .addr = MMCX, .data = 5, .wait = true };
	const struct tcs_cmd attempt[] = { { .addr = GPU }, { .addr = SH1 }, successful };
	u32 one = 1, chunks[] = { 1, 2 };
	char text[128];
	size_t after_deadline;
	int res = addr == MM0 ? MM_BOOT_MM0 : MM_BOOT_MM1;

	reset_fixture(true, addr, NO_FAULT);
	prepare_diagnostic();
	assert(rpmh_write_batch_active(&consumer, &rail, &one, 1) == 0);
	assert(rpmh_write_batch_active(&consumer, &successful, &one, 1) == 0);
	snprintf(text, sizeof(text), "MM boot first-ack addr=%#x", addr);
	assert(strstr(diag_log, text));

	rail.wait = false;
	rail.data = 1;
	assert(rpmh_write_batch_active(&consumer, &rail, &one, 1) == 0);
	assert(controller.mm_boot->last_ack[MM_BOOT_MMCX].data == 5);
	assert(controller.mm_boot->last_mmcx.data == 1 && !controller.mm_boot->last_mmcx.rr);

	injected_fault = STUCK_RESPONSE;
	assert(rpmh_write_batch_active(&consumer, attempt, chunks, 2) == -ETIMEDOUT);
	assert(jiffies == 10000 && live == 1 && reports == 1);
	assert(controller.tcs_stalled[0] == BIT(1));
	assert(strstr(diag_log, "slot=1 in-use=0x2 rsc=0/0 irq_ns=0/0"));
	snprintf(text, sizeof(text), "guarded_addr=%#x", addr);
	assert(strstr(diag_log, text));
	snprintf(text, sizeof(text), "registers cmd=1 addr=%#x data=0x60000001 msgid=0x10108 status=0x100", addr);
	assert(strstr(diag_log, text));
	snprintf(text, sizeof(text), "prior-ack addr=%#x", addr);
	assert(strstr(diag_log, text));
	assert(strstr(diag_log, "prior-mmcx-submit addr=0x30080"));
	assert(controller.mm_boot->slots[1].prior_ack[res].data == successful.data);
	assert(controller.mm_boot->slots[1].prior_mmcx.data == 1);

	after_deadline = strlen(diag_log);
	assert(single_cmd(SH1) == -ETIMEDOUT);
	assert(jiffies == 10000 && strlen(diag_log) == after_deadline);

	controller.cmd_regs[1][1][RSC_DRV_CMD_STATUS] |= CMD_STATUS_COMPL;
	controller.irq_regs[RSC_DRV_IRQ_STATUS] = BIT(1);
	deliver_irq();
	assert(!live && !controller.tcs_stalled[0] && !controller.tcs_in_use[0]);
	assert(single_cmd(SH1) == 0);
	finish_diagnostic();
	printf("PASS %#x: first-deadline snapshot of guarded slot with earlier same-word acknowledgement and MMCX downvote; rollback still rejects immediately; normal IRQ recovers\n",
	       addr);
}

static void diagnostic_without_mark(void)
{
	reset_fixture(false, MM0, ACK_NO_IRQ);
	prepare_diagnostic();
	assert(single_cmd(MM0) == -ETIMEDOUT);
	assert(jiffies == 10000 && live == 1 && !reports && !controller.tcs_stalled[0]);
	assert(strstr(diag_log, "slot=0 in-use=0x1 rsc=0/0 irq_ns=0/0"));
	assert(strstr(diag_log, "guarded_addr=0 pid="));
	assert(strstr(diag_log, "status=0x10100"));
	late_irq();
	finish_diagnostic();
	puts("PASS diagnostic-only mode captures an ACK-without-IRQ deadline without marking the slot");
}

static void diagnostic_retired_slot(void)
{
	const struct tcs_cmd mm = { .addr = MM0, .data = 0x6fffffff, .wait = true };
	struct rpmh_request *owner;

	reset_fixture(true, MM0, NO_FAULT);
	prepare_diagnostic();
	owner = rpmh_alloc_req(&consumer, RPMH_ACTIVE_ONLY_STATE, &mm, 1, false, false);
	refcount_inc(&owner->refcnt);
	assert(rpmh_rsc_send_data(&controller, &owner->msg, true) == 0);
	deliver_irq();
	assert(owner->completion.done && !controller.tcs_in_use[0]);
	rpmh_rsc_batch_timeout(&controller, &owner, 1);
	assert(!controller.tcs_stalled[0] && !reports);
	assert(strstr(diag_log, "slot=-1") && strstr(diag_log, "last-ack addr=0x50030"));
	assert(!strstr(diag_log, "MM boot registers"));
	rpmh_put_req(owner);
	finish_diagnostic();
	puts("PASS retired owner preserves the sent payload and ACK history; the slot is left alone");
}

int main(void)
{'''.lstrip())
s = replace(s, "\tunrelated_slot_ownership();\n\treturn 0;", """	unrelated_slot_ownership();
	assert(!*diag_log);
	compare_diagnostic(MM0);
	compare_diagnostic(MM1);
	diagnostic_without_mark();
	diagnostic_retired_slot();
	return 0;""")
(scratch / "guard-observe-test.c").write_text(s)
