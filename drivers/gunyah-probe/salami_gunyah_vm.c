// SPDX-License-Identifier: GPL-2.0-only
/*
 * Stage 2A Gunyah VM lifecycle test driver for PHB110.
 * Allocates 4 MiB CMA RAM, loads unsigned proof-of-life ARM64 guest stub + DTB,
 * lends memory to a newly allocated VMID, calls VM_CONFIG_IMAGE(auth=0), VM_INIT,
 * VM_START, waits for PSCI SYSTEM_OFF, then performs VM_RESET -> MEM_RECLAIM ->
 * VM_DEALLOCATE and reads back the guest mailbox ONLY if MEM_RECLAIM succeeds.
 */

#include <linux/cma.h>
#include <linux/delay.h>
#include <linux/dma-map-ops.h>
#include <linux/dma-mapping.h>
#include <linux/firmware/qcom/qcom_scm.h>
#include <linux/interrupt.h>
#include <linux/mm.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/sizes.h>
#include <linux/slab.h>
#include <linux/types.h>
#include <linux/wait.h>

#include "guest_payload.h"

static bool use_scm_assign;
module_param(use_scm_assign, bool, 0444);
MODULE_PARM_DESC(use_scm_assign, "Call qcom_scm_assign_mem before MEM_LEND and after MEM_RECLAIM");

#define GH_MSGQ_MAX_MSG_SIZE	240
#define GH_MSGQ_TX_PUSH		BIT(0)

#define GH_RM_HDR_VER_1		0x1
#define GH_RM_HDR_WORDS		0x2
#define GH_RM_TYPE_CONT		0x0
#define GH_RM_TYPE_REQ		0x1
#define GH_RM_TYPE_RPLY		0x2
#define GH_RM_TYPE_NOTIF	0x3

#define GH_RM_CALL_MEM_LEND		0x51000012
#define GH_RM_CALL_MEM_RECLAIM		0x51000015
#define GH_RM_CALL_VM_ALLOCATE		0x56000001
#define GH_RM_CALL_VM_DEALLOCATE	0x56000002
#define GH_RM_CALL_VM_START		0x56000004
#define GH_RM_CALL_VM_STOP		0x56000005
#define GH_RM_CALL_VM_RESET		0x56000006
#define GH_RM_CALL_VM_CONFIG_IMAGE	0x56000009
#define GH_RM_CALL_VM_INIT		0x5600000B
#define GH_RM_CALL_VM_GET_STATE		0x56000017
#define GH_RM_CALL_VM_GET_HYP_RES	0x56000020

#define GH_RM_NOTIF_VM_EXITED		0x56100001
#define GH_RM_NOTIF_VM_SHUTDOWN		0x56100002
#define GH_RM_NOTIF_VM_STATUS		0x56100008

#define GH_ERROR_MSGQUEUE_EMPTY		60

#define GH_VM_STATUS_READY		2
#define GH_VM_STATUS_EXITED		9
#define GH_VM_STATUS_RESET		11

#define GUEST_RAM_SIZE			SZ_4M
#define GUEST_RAM_PAGES			(GUEST_RAM_SIZE / PAGE_SIZE)
#define GUEST_RAM_ALIGN_ORDER		9 /* 2 MiB */
#define GUEST_DTB_OFFSET		0x100000
#define GUEST_MAILBOX_OFFSET		0x200000

struct gh_rm_hdr {
	u8 ver_words;
	u8 type_frags;
	__le16 seq;
	__le32 msg_id;
} __packed;

struct gh_mem_lend_req {
	u8 mem_type;
	u8 res1;
	u8 flags;
	u8 res2;
	__le32 label;
	__le32 n_acl;
	__le16 acl_vmid;
	u8 acl_perms;
	u8 acl_res;
	__le16 n_sgl;
	__le16 sgl_res;
	__le64 sgl_ipa;
	__le64 sgl_size;
	__le16 n_attr;
	__le16 attr_res;
} __packed;

struct gh_vm_config_image_req {
	__le16 vmid;
	__le16 auth_mech;
	__le32 mem_handle;
	__le64 image_offset;
	__le64 image_size;
	__le64 dtb_offset;
	__le64 dtb_size;
} __packed;

struct gh_vm_stop_req {
	__le16 vmid;
	u8 flags;
	u8 res;
	__le32 stop_reason;
} __packed;

struct gh_vm_ctx {
	struct device *dev;
	u64 tx_capid;
	u64 rx_capid;
	int tx_irq;
	int rx_irq;
	atomic_t rx_irqs;
	atomic_t tx_irqs;
	atomic_t rx_pending;
	wait_queue_head_t rx_wq;
	u16 next_seq;
	u16 target_vmid;
	u8 last_vm_status;
	bool vm_exited;
	u16 exit_type;
};

static inline int gh_hcall_msgq_send(u64 capid, size_t size, const void *buf,
				     u64 flags, bool *not_full)
{
	register u64 x0 asm("x0") = capid;
	register u64 x1 asm("x1") = size;
	register u64 x2 asm("x2") = (unsigned long)buf;
	register u64 x3 asm("x3") = flags;
	register u64 x4 asm("x4") = 0;
	register u64 x5 asm("x5") = 0;
	register u64 x6 asm("x6") = 0;
	register u64 x7 asm("x7") = 0;

	asm volatile("hvc #0x601b\n"
		     : "+r"(x0), "+r"(x1), "+r"(x2), "+r"(x3),
		       "+r"(x4), "+r"(x5), "+r"(x6), "+r"(x7)
		     :
		     : "x9", "x10", "x11", "x12", "x13", "x14", "x15",
		       "x16", "x17", "x18", "memory");
	if (not_full)
		*not_full = !!x1;
	return (int)x0;
}

static inline int gh_hcall_msgq_recv(u64 capid, void *buf, size_t max_size,
				     size_t *recv_size, bool *not_empty)
{
	register u64 x0 asm("x0") = capid;
	register u64 x1 asm("x1") = (unsigned long)buf;
	register u64 x2 asm("x2") = max_size;
	register u64 x3 asm("x3") = 0;
	register u64 x4 asm("x4") = 0;
	register u64 x5 asm("x5") = 0;
	register u64 x6 asm("x6") = 0;
	register u64 x7 asm("x7") = 0;

	asm volatile("hvc #0x601c\n"
		     : "+r"(x0), "+r"(x1), "+r"(x2), "+r"(x3),
		       "+r"(x4), "+r"(x5), "+r"(x6), "+r"(x7)
		     :
		     : "x9", "x10", "x11", "x12", "x13", "x14", "x15",
		       "x16", "x17", "x18", "memory");
	if (!x0) {
		if (recv_size)
			*recv_size = (size_t)x1;
		if (not_empty)
			*not_empty = !!x2;
	}
	return (int)x0;
}

static irqreturn_t gh_tx_isr(int irq, void *data)
{
	struct gh_vm_ctx *ctx = data;

	atomic_inc(&ctx->tx_irqs);
	return IRQ_HANDLED;
}

static irqreturn_t gh_rx_isr(int irq, void *data)
{
	struct gh_vm_ctx *ctx = data;

	atomic_inc(&ctx->rx_irqs);
	atomic_set(&ctx->rx_pending, 1);
	wake_up_interruptible(&ctx->rx_wq);
	return IRQ_HANDLED;
}

static void gh_handle_notif(struct gh_vm_ctx *ctx, const u8 *rx, size_t sz)
{
	const struct gh_rm_hdr *rh = (const struct gh_rm_hdr *)rx;
	u32 msg_id = le32_to_cpu(rh->msg_id);
	const u8 *p = rx + sizeof(*rh);
	size_t plen = sz - sizeof(*rh);

	if (msg_id == GH_RM_NOTIF_VM_STATUS && plen >= 8) {
		u16 vmid = le16_to_cpu(*(__le16 *)(p + 0));
		u8 vm_st = p[4];
		u8 os_st = p[5];
		u16 app_st = le16_to_cpu(*(__le16 *)(p + 6));

		pr_info("SALAMI_GH: NOTIF_VM_STATUS vmid=%u vm=%u os=%u app=%u\n",
			vmid, vm_st, os_st, app_st);
		if (vmid == ctx->target_vmid) {
			ctx->last_vm_status = vm_st;
			if (vm_st == GH_VM_STATUS_EXITED)
				ctx->vm_exited = true;
		}
	} else if (msg_id == GH_RM_NOTIF_VM_EXITED && plen >= 4) {
		u16 vmid = le16_to_cpu(*(__le16 *)(p + 0));
		u16 exit_type = le16_to_cpu(*(__le16 *)(p + 2));

		pr_info("SALAMI_GH: NOTIF_VM_EXITED vmid=%u exit_type=%u plen=%zu\n",
			vmid, exit_type, plen);
		if (plen > 4)
			print_hex_dump(KERN_INFO, "SALAMI_GH:   exit ", DUMP_PREFIX_OFFSET,
				       16, 1, p, plen, false);
		if (vmid == ctx->target_vmid) {
			ctx->vm_exited = true;
			ctx->exit_type = exit_type;
		}
	} else if (msg_id == GH_RM_NOTIF_VM_SHUTDOWN) {
		pr_info("SALAMI_GH: NOTIF_VM_SHUTDOWN plen=%zu\n", plen);
	} else {
		pr_info("SALAMI_GH: NOTIF msg_id=0x%x plen=%zu\n", msg_id, plen);
	}
}

static int gh_recv_one(struct gh_vm_ctx *ctx, u8 *pkt, size_t *out_len,
		       unsigned long timeout_ms)
{
	unsigned long deadline = jiffies + msecs_to_jiffies(timeout_ms);
	bool not_empty = false;
	int gh_ret;

	for (;;) {
		gh_ret = gh_hcall_msgq_recv(ctx->rx_capid, pkt,
					    GH_MSGQ_MAX_MSG_SIZE,
					    out_len, &not_empty);
		if (gh_ret == 0) {
			if (!not_empty)
				atomic_set(&ctx->rx_pending, 0);
			return 0;
		}
		if (gh_ret != GH_ERROR_MSGQUEUE_EMPTY)
			return gh_ret;
		atomic_set(&ctx->rx_pending, 0);
		if (time_after_eq(jiffies, deadline))
			return -ETIMEDOUT;
		wait_event_timeout(ctx->rx_wq, atomic_read(&ctx->rx_pending) != 0,
				   msecs_to_jiffies(50));
	}
}

static int gh_rm_call(struct gh_vm_ctx *ctx, u32 msg_id,
		      const void *req_data, size_t req_len,
		      u32 *rm_err, u8 *resp_buf, size_t resp_cap,
		      size_t *resp_len)
{
	u8 tx[GH_MSGQ_MAX_MSG_SIZE];
	u8 rx[GH_MSGQ_MAX_MSG_SIZE];
	struct gh_rm_hdr *hdr = (struct gh_rm_hdr *)tx;
	size_t total_tx = sizeof(*hdr) + req_len;
	u16 seq = ++ctx->next_seq;
	bool not_full = false;
	int ret, frags, i;
	size_t rx_sz = 0, copied = 0;

	if (total_tx > sizeof(tx))
		return -EINVAL;
	memset(tx, 0, total_tx);
	hdr->ver_words = GH_RM_HDR_VER_1 | (GH_RM_HDR_WORDS << 4);
	hdr->type_frags = GH_RM_TYPE_REQ;
	hdr->seq = cpu_to_le16(seq);
	hdr->msg_id = cpu_to_le32(msg_id);
	if (req_len)
		memcpy(tx + sizeof(*hdr), req_data, req_len);

	ret = gh_hcall_msgq_send(ctx->tx_capid, total_tx, tx,
				 GH_MSGQ_TX_PUSH, &not_full);
	if (ret) {
		pr_err("SALAMI_GH: msgq_send(0x%x) gh_err=%d\n", msg_id, ret);
		return -EIO;
	}

	for (;;) {
		struct gh_rm_hdr *rh = (struct gh_rm_hdr *)rx;
		u8 type;

		ret = gh_recv_one(ctx, rx, &rx_sz, 3000);
		if (ret)
			return ret;
		if (rx_sz < sizeof(*rh))
			return -EPROTO;
		type = rh->type_frags & 0x3;
		if (type == GH_RM_TYPE_NOTIF) {
			gh_handle_notif(ctx, rx, rx_sz);
			continue;
		}
		if (type != GH_RM_TYPE_RPLY || le16_to_cpu(rh->seq) != seq ||
		    le32_to_cpu(rh->msg_id) != msg_id)
			continue;
		if (rx_sz < sizeof(*rh) + 4)
			return -EPROTO;
		*rm_err = le32_to_cpu(*(__le32 *)(rx + sizeof(*rh)));
		if (rx_sz > sizeof(*rh) + 4 && resp_buf) {
			size_t chunk = min(rx_sz - sizeof(*rh) - 4, resp_cap);

			memcpy(resp_buf, rx + sizeof(*rh) + 4, chunk);
			copied = chunk;
		}
		frags = (rh->type_frags >> 2) & 0x3f;
		for (i = 0; i < frags; i++) {
			size_t csz = 0;

			ret = gh_recv_one(ctx, rx, &csz, 3000);
			if (ret)
				return ret;
			if (csz >= sizeof(*rh) && (rx[1] & 0x3) == GH_RM_TYPE_CONT &&
			    csz > sizeof(*rh) && resp_buf && copied < resp_cap) {
				size_t chunk = min(csz - sizeof(*rh),
						   resp_cap - copied);

				memcpy(resp_buf + copied, rx + sizeof(*rh), chunk);
				copied += chunk;
			}
		}
		if (resp_len)
			*resp_len = copied;
		return 0;
	}
}

static u8 gh_poll_vm_state(struct gh_vm_ctx *ctx, u16 vmid)
{
	u8 req[4] = { 0 };
	u8 resp[16] = { 0 };
	u32 err = 0;
	size_t rlen = 0;

	*(__le16 *)req = cpu_to_le16(vmid);
	if (!gh_rm_call(ctx, GH_RM_CALL_VM_GET_STATE, req, sizeof(req),
			&err, resp, sizeof(resp), &rlen) && err == 0 && rlen >= 1) {
		ctx->last_vm_status = resp[0];
		return resp[0];
	}
	return ctx->last_vm_status;
}

static void gh_drain_notifs(struct gh_vm_ctx *ctx, unsigned long wait_ms)
{
	u8 rx[GH_MSGQ_MAX_MSG_SIZE];
	size_t rx_sz = 0;
	unsigned long deadline = jiffies + msecs_to_jiffies(wait_ms);

	while (time_before(jiffies, deadline)) {
		if (gh_recv_one(ctx, rx, &rx_sz, 100) == 0) {
			if (rx_sz >= sizeof(struct gh_rm_hdr) &&
			    (rx[1] & 0x3) == GH_RM_TYPE_NOTIF)
				gh_handle_notif(ctx, rx, rx_sz);
		}
		if (ctx->vm_exited)
			break;
	}
}

static int gh_wait_status(struct gh_vm_ctx *ctx, u16 vmid, u8 want,
			  unsigned long timeout_ms)
{
	unsigned long deadline = jiffies + msecs_to_jiffies(timeout_ms);
	u8 rx[GH_MSGQ_MAX_MSG_SIZE];
	size_t rx_sz = 0;

	while (time_before(jiffies, deadline)) {
		if (ctx->last_vm_status == want)
			return 0;
		if (gh_recv_one(ctx, rx, &rx_sz, 150) == 0) {
			if (rx_sz >= sizeof(struct gh_rm_hdr) &&
			    (rx[1] & 0x3) == GH_RM_TYPE_NOTIF)
				gh_handle_notif(ctx, rx, rx_sz);
		} else {
			u8 st = gh_poll_vm_state(ctx, vmid);

			if (st == want)
				return 0;
			if (want == GH_VM_STATUS_READY && st == 8) /* INIT_FAILED */
				return -EIO;
		}
	}
	return -ETIMEDOUT;
}

static int gh_vm_probe_fn(struct platform_device *pdev)
{
	struct gh_vm_ctx *ctx;
	struct device_node *np = pdev->dev.of_node;
	struct cma *cma;
	struct page *pg = NULL;
	phys_addr_t phys = 0;
	dma_addr_t dma = DMA_MAPPING_ERROR;
	void *virt = NULL;
	struct gh_mem_lend_req lend_req;
	struct gh_vm_config_image_req cfg_req;
	struct gh_vm_stop_req stop_req;
	u8 req4[4], resp[512];
	u32 err = 0, mem_handle = 0;
	size_t rlen = 0;
	u16 vmid = 0;
	bool scm_assigned = false, lent = false, reclaim_ok = false, mapped = false;
	bool started = false, configured = false;
	u64 src_perms = BIT(QCOM_SCM_VMID_HLOS);
	struct qcom_scm_vmperm dst_perm;
	struct qcom_scm_vmperm hlos_perm;
	int ret;

	ctx = devm_kzalloc(&pdev->dev, sizeof(*ctx), GFP_KERNEL);
	if (!ctx)
		return -ENOMEM;
	ctx->dev = &pdev->dev;
	init_waitqueue_head(&ctx->rx_wq);
	platform_set_drvdata(pdev, ctx);

	ret = of_property_read_u64_index(np, "reg", 0, &ctx->tx_capid);
	if (ret)
		return ret;
	ret = of_property_read_u64_index(np, "reg", 1, &ctx->rx_capid);
	if (ret)
		return ret;
	ctx->tx_irq = platform_get_irq(pdev, 0);
	ctx->rx_irq = platform_get_irq(pdev, 1);
	if (ctx->tx_irq < 0 || ctx->rx_irq < 0)
		return -ENODEV;

	ret = devm_request_irq(&pdev->dev, ctx->tx_irq, gh_tx_isr, 0,
			       "salami_gh_vm_tx", ctx);
	if (ret)
		return ret;
	ret = devm_request_irq(&pdev->dev, ctx->rx_irq, gh_rx_isr, 0,
			       "salami_gh_vm_rx", ctx);
	if (ret)
		return ret;

	dma_set_mask_and_coherent(&pdev->dev, DMA_BIT_MASK(64));

	cma = dev_get_cma_area(&pdev->dev);
	if (!cma) {
		pr_err("SALAMI_GH: no CMA area\n");
		return 0;
	}
	pg = cma_alloc(cma, GUEST_RAM_PAGES, GUEST_RAM_ALIGN_ORDER, false);
	if (!pg) {
		pr_err("SALAMI_GH: cma_alloc(4M, 2M-align) failed\n");
		return 0;
	}
	phys = page_to_phys(pg);
	virt = page_address(pg);
	pr_info("SALAMI_GH: CMA guest RAM phys=%pa size=0x%x use_scm_assign=%d stub=%zu dtb=%zu\n",
		&phys, GUEST_RAM_SIZE, use_scm_assign,
		sizeof(guest_stub_bin), sizeof(guest_min_dtb));

	if (!IS_ALIGNED(phys, SZ_2M)) {
		pr_err("SALAMI_GH: phys not 2M aligned\n");
		cma_release(cma, pg, GUEST_RAM_PAGES);
		return 0;
	}

	memset(virt, 0, GUEST_RAM_SIZE);
	memcpy(virt, guest_stub_bin, sizeof(guest_stub_bin));
	memcpy(virt + GUEST_DTB_OFFSET, guest_min_dtb, sizeof(guest_min_dtb));
	dma = dma_map_single(&pdev->dev, virt, GUEST_RAM_SIZE, DMA_BIDIRECTIONAL);
	if (dma_mapping_error(&pdev->dev, dma) || dma != phys) {
		pr_err("SALAMI_GH: dma_map_single failed or bounced dma=%pad phys=%pa\n",
		       &dma, &phys);
		if (!dma_mapping_error(&pdev->dev, dma))
			dma_unmap_single(&pdev->dev, dma, GUEST_RAM_SIZE, DMA_BIDIRECTIONAL);
		cma_release(cma, pg, GUEST_RAM_PAGES);
		return 0;
	}
	mapped = true;

	gh_drain_notifs(ctx, 150);

	/* 1. VM_ALLOCATE */
	memset(req4, 0, sizeof(req4));
	ret = gh_rm_call(ctx, GH_RM_CALL_VM_ALLOCATE, req4, sizeof(req4),
			 &err, resp, sizeof(resp), &rlen);
	pr_info("SALAMI_GH: VM_ALLOCATE ret=%d err=%u rlen=%zu\n", ret, err, rlen);
	if (ret || err || rlen < 4)
		goto out_cleanup;
	vmid = (u16)le32_to_cpu(*(__le32 *)resp);
	ctx->target_vmid = vmid;
	pr_info("SALAMI_GH: VMID=%u\n", vmid);

	/* Optional hyp_assign */
	if (use_scm_assign) {
		dst_perm.vmid = vmid;
		dst_perm.perm = QCOM_SCM_PERM_RWX;
		ret = qcom_scm_assign_mem(phys, GUEST_RAM_SIZE, &src_perms, &dst_perm, 1);
		pr_info("SALAMI_GH: qcom_scm_assign_mem(HLOS->%u) ret=%d\n", vmid, ret);
		if (ret)
			goto out_cleanup;
		scm_assigned = true;
	}

	/* 2. MEM_LEND */
	memset(&lend_req, 0, sizeof(lend_req));
	lend_req.mem_type = 0; /* NORMAL */
	lend_req.flags = 0;
	lend_req.label = cpu_to_le32(0);
	lend_req.n_acl = cpu_to_le32(1);
	lend_req.acl_vmid = cpu_to_le16(vmid);
	lend_req.acl_perms = 0x7; /* R|W|X */
	lend_req.n_sgl = cpu_to_le16(1);
	lend_req.sgl_ipa = cpu_to_le64(phys);
	lend_req.sgl_size = cpu_to_le64(GUEST_RAM_SIZE);
	lend_req.n_attr = cpu_to_le16(0);

	ret = gh_rm_call(ctx, GH_RM_CALL_MEM_LEND, &lend_req, sizeof(lend_req),
			 &err, resp, sizeof(resp), &rlen);
	pr_info("SALAMI_GH: MEM_LEND ret=%d err=%u rlen=%zu\n", ret, err, rlen);
	if (ret || err || rlen < 4)
		goto out_cleanup;
	mem_handle = le32_to_cpu(*(__le32 *)resp);
	lent = true;
	pr_info("SALAMI_GH: MEM_HANDLE=0x%x\n", mem_handle);

	/* 3. VM_CONFIG_IMAGE(auth_mech=0 / GH_VM_UNAUTH) */
	memset(&cfg_req, 0, sizeof(cfg_req));
	cfg_req.vmid = cpu_to_le16(vmid);
	cfg_req.auth_mech = cpu_to_le16(0);
	cfg_req.mem_handle = cpu_to_le32(mem_handle);
	cfg_req.image_offset = cpu_to_le64(0);
	cfg_req.image_size = cpu_to_le64(0x1000);
	cfg_req.dtb_offset = cpu_to_le64(GUEST_DTB_OFFSET);
	cfg_req.dtb_size = cpu_to_le64(sizeof(guest_min_dtb));

	ret = gh_rm_call(ctx, GH_RM_CALL_VM_CONFIG_IMAGE, &cfg_req, sizeof(cfg_req),
			 &err, resp, sizeof(resp), &rlen);
	pr_info("SALAMI_GH: VM_CONFIG_IMAGE(unauth) ret=%d err=%u rlen=%zu\n",
		ret, err, rlen);
	if (ret || err)
		goto out_cleanup;
	configured = true;

	/* 4. VM_INIT */
	memset(req4, 0, sizeof(req4));
	*(__le16 *)req4 = cpu_to_le16(vmid);
	ret = gh_rm_call(ctx, GH_RM_CALL_VM_INIT, req4, sizeof(req4),
			 &err, resp, sizeof(resp), &rlen);
	pr_info("SALAMI_GH: VM_INIT ret=%d err=%u rlen=%zu\n", ret, err, rlen);
	if (ret || err)
		goto out_cleanup;

	ret = gh_wait_status(ctx, vmid, GH_VM_STATUS_READY, 3000);
	pr_info("SALAMI_GH: WAIT_READY ret=%d status=%u\n", ret, ctx->last_vm_status);

	/* Query hyp resources for Stage 2B info */
	memset(req4, 0, sizeof(req4));
	*(__le16 *)req4 = cpu_to_le16(vmid);
	if (!gh_rm_call(ctx, GH_RM_CALL_VM_GET_HYP_RES, req4, sizeof(req4),
			&err, resp, sizeof(resp), &rlen)) {
		pr_info("SALAMI_GH: VM_GET_HYP_RES err=%u rlen=%zu\n", err, rlen);
		if (rlen)
			print_hex_dump(KERN_INFO, "SALAMI_GH:   res ",
				       DUMP_PREFIX_OFFSET, 16, 1, resp,
				       min_t(size_t, rlen, 256), false);
	}

	/* 5. VM_START */
	memset(req4, 0, sizeof(req4));
	*(__le16 *)req4 = cpu_to_le16(vmid);
	ret = gh_rm_call(ctx, GH_RM_CALL_VM_START, req4, sizeof(req4),
			 &err, resp, sizeof(resp), &rlen);
	pr_info("SALAMI_GH: VM_START ret=%d err=%u rlen=%zu\n", ret, err, rlen);
	if (ret || err)
		goto out_cleanup;
	started = true;

	gh_drain_notifs(ctx, 5000);
	pr_info("SALAMI_GH: AFTER_RUN exited=%d exit_type=%u status=%u\n",
		ctx->vm_exited, ctx->exit_type, ctx->last_vm_status);

	if (!ctx->vm_exited) {
		memset(&stop_req, 0, sizeof(stop_req));
		stop_req.vmid = cpu_to_le16(vmid);
		stop_req.flags = 1; /* FORCE_STOP */
		stop_req.stop_reason = cpu_to_le32(3);
		ret = gh_rm_call(ctx, GH_RM_CALL_VM_STOP, &stop_req, sizeof(stop_req),
				 &err, resp, sizeof(resp), &rlen);
		pr_info("SALAMI_GH: VM_STOP ret=%d err=%u\n", ret, err);
		gh_drain_notifs(ctx, 2000);
	}

out_cleanup:
	if (configured || started) {
		memset(req4, 0, sizeof(req4));
		*(__le16 *)req4 = cpu_to_le16(vmid);
		ret = gh_rm_call(ctx, GH_RM_CALL_VM_RESET, req4, sizeof(req4),
				 &err, resp, sizeof(resp), &rlen);
		pr_info("SALAMI_GH: VM_RESET ret=%d err=%u\n", ret, err);
		if (!ret && !err)
			gh_wait_status(ctx, vmid, GH_VM_STATUS_RESET, 2000);
	}
	if (lent) {
		u8 recl[8] = { 0 };

		*(__le32 *)recl = cpu_to_le32(mem_handle);
		ret = gh_rm_call(ctx, GH_RM_CALL_MEM_RECLAIM, recl, sizeof(recl),
				 &err, resp, sizeof(resp), &rlen);
		pr_info("SALAMI_GH: MEM_RECLAIM ret=%d err=%u\n", ret, err);
		if (!ret && !err)
			reclaim_ok = true;
	} else {
		reclaim_ok = true;
	}
	if (scm_assigned && reclaim_ok) {
		u64 dst_src = BIT(vmid);

		hlos_perm.vmid = QCOM_SCM_VMID_HLOS;
		hlos_perm.perm = QCOM_SCM_PERM_RWX;
		ret = qcom_scm_assign_mem(phys, GUEST_RAM_SIZE, &dst_src, &hlos_perm, 1);
		pr_info("SALAMI_GH: qcom_scm_assign_mem(%u->HLOS) ret=%d\n", vmid, ret);
	}
	if (vmid) {
		memset(req4, 0, sizeof(req4));
		*(__le16 *)req4 = cpu_to_le16(vmid);
		ret = gh_rm_call(ctx, GH_RM_CALL_VM_DEALLOCATE, req4, sizeof(req4),
				 &err, resp, sizeof(resp), &rlen);
		pr_info("SALAMI_GH: VM_DEALLOCATE(%u) ret=%d err=%u\n", vmid, ret, err);
	}

	if (reclaim_ok) {
		u64 *mb;

		if (mapped)
			dma_unmap_single(&pdev->dev, dma, GUEST_RAM_SIZE, DMA_BIDIRECTIONAL);
		mb = (u64 *)(virt + GUEST_MAILBOX_OFFSET);
		pr_info("SALAMI_GH: VM_MAILBOX magic=0x%llx dtb_ipa=0x%llx el=0x%llx mpidr=0x%llx cntpct=0x%llx midr=0x%llx\n",
			mb[0], mb[1], mb[2], mb[3], mb[4], mb[5]);
		cma_release(cma, pg, GUEST_RAM_PAGES);
	} else {
		pr_err("SALAMI_GH: MEM_RECLAIM_FAILED skipping read/free to protect HLOS\n");
	}

	pr_info("SALAMI_GH: STAGE2A_DONE tx_irqs=%d rx_irqs=%d\n",
		atomic_read(&ctx->tx_irqs), atomic_read(&ctx->rx_irqs));
	return 0;
}

static const struct of_device_id gh_vm_of_match[] = {
	{ .compatible = "qcom,resource-manager-1-0" },
	{ }
};
MODULE_DEVICE_TABLE(of, gh_vm_of_match);

static struct platform_driver gh_vm_probe_driver = {
	.probe = gh_vm_probe_fn,
	.driver = {
		.name = "salami_gunyah_vm",
		.of_match_table = gh_vm_of_match,
	},
};
module_platform_driver(gh_vm_probe_driver);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("PHB110 Gunyah Stage 2A unsigned guest execution test driver");
