// SPDX-License-Identifier: GPL-2.0-only
/*
 * Minimal Gunyah Hypervisor + Resource Manager RPC diagnostic driver for PHB110.
 * Non-destructive: queries HYP_IDENTIFY, RM identity/features/host-type/vm-get-id,
 * and performs a single VM_ALLOCATE + immediate VM_DEALLOCATE round-trip.
 */

#include <linux/delay.h>
#include <linux/interrupt.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/slab.h>
#include <linux/types.h>
#include <linux/wait.h>

#define GH_MSGQ_MAX_MSG_SIZE	240
#define GH_MSGQ_TX_PUSH		BIT(0)

#define GH_RM_HDR_VER_1		0x1
#define GH_RM_HDR_WORDS		0x2
#define GH_RM_TYPE_CONT		0x0
#define GH_RM_TYPE_REQ		0x1
#define GH_RM_TYPE_RPLY		0x2
#define GH_RM_TYPE_NOTIF	0x3

#define GH_RM_CALL_GET_IDENT		0x00000001
#define GH_RM_CALL_GET_FEATURES		0x00000002
#define GH_RM_CALL_VM_ALLOCATE		0x56000001
#define GH_RM_CALL_VM_DEALLOCATE	0x56000002
#define GH_RM_CALL_VM_GET_ID		0x56000010
#define GH_RM_CALL_VM_HOST_GET_TYPE	0x560000A0

#define GH_ERROR_MSGQUEUE_EMPTY		60

struct gh_rm_hdr {
	u8 ver_words;
	u8 type_frags;
	__le16 seq;
	__le32 msg_id;
} __packed;

struct gh_rm_probe {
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
};

struct gh_hcall_res {
	u64 r0, r1, r2, r3;
};

static inline void gh_hcall_hyp_identify(struct gh_hcall_res *out)
{
	register u64 x0 asm("x0") = 0;
	register u64 x1 asm("x1") = 0;
	register u64 x2 asm("x2") = 0;
	register u64 x3 asm("x3") = 0;
	register u64 x4 asm("x4") = 0;
	register u64 x5 asm("x5") = 0;
	register u64 x6 asm("x6") = 0;
	register u64 x7 asm("x7") = 0;

	asm volatile("hvc #0x6000\n"
		     : "+r"(x0), "+r"(x1), "+r"(x2), "+r"(x3),
		       "+r"(x4), "+r"(x5), "+r"(x6), "+r"(x7)
		     :
		     : "x9", "x10", "x11", "x12", "x13", "x14", "x15",
		       "x16", "x17", "x18", "memory");
	out->r0 = x0;
	out->r1 = x1;
	out->r2 = x2;
	out->r3 = x3;
}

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

static irqreturn_t gh_rm_tx_isr(int irq, void *data)
{
	struct gh_rm_probe *rm = data;

	atomic_inc(&rm->tx_irqs);
	return IRQ_HANDLED;
}

static irqreturn_t gh_rm_rx_isr(int irq, void *data)
{
	struct gh_rm_probe *rm = data;

	atomic_inc(&rm->rx_irqs);
	atomic_set(&rm->rx_pending, 1);
	wake_up_interruptible(&rm->rx_wq);
	return IRQ_HANDLED;
}

static int gh_rm_recv_one(struct gh_rm_probe *rm, u8 *pkt, size_t *out_len,
			  unsigned long timeout_ms)
{
	unsigned long deadline = jiffies + msecs_to_jiffies(timeout_ms);
	bool not_empty = false;
	int gh_ret;

	for (;;) {
		gh_ret = gh_hcall_msgq_recv(rm->rx_capid, pkt,
					    GH_MSGQ_MAX_MSG_SIZE,
					    out_len, &not_empty);
		if (gh_ret == 0) {
			if (!not_empty)
				atomic_set(&rm->rx_pending, 0);
			return 0;
		}
		if (gh_ret != GH_ERROR_MSGQUEUE_EMPTY)
			return gh_ret;
		atomic_set(&rm->rx_pending, 0);
		if (time_after_eq(jiffies, deadline))
			return -ETIMEDOUT;
		wait_event_timeout(rm->rx_wq, atomic_read(&rm->rx_pending) != 0,
				   msecs_to_jiffies(50));
	}
}

static int gh_rm_call(struct gh_rm_probe *rm, u32 msg_id,
		      const void *req_data, size_t req_len,
		      u32 *rm_err, u8 *resp_buf, size_t resp_cap,
		      size_t *resp_len)
{
	u8 tx[GH_MSGQ_MAX_MSG_SIZE];
	u8 rx[GH_MSGQ_MAX_MSG_SIZE];
	struct gh_rm_hdr *hdr = (struct gh_rm_hdr *)tx;
	size_t total_tx = sizeof(*hdr) + req_len;
	u16 seq = ++rm->next_seq;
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

	ret = gh_hcall_msgq_send(rm->tx_capid, total_tx, tx,
				 GH_MSGQ_TX_PUSH, &not_full);
	if (ret) {
		pr_err("SALAMI_GH: msgq_send(0x%x) gh_err=%d\n", msg_id, ret);
		return -EIO;
	}

	for (;;) {
		struct gh_rm_hdr *rh = (struct gh_rm_hdr *)rx;
		u8 type;

		ret = gh_rm_recv_one(rm, rx, &rx_sz, 2000);
		if (ret)
			return ret;
		if (rx_sz < sizeof(*rh))
			return -EPROTO;
		type = rh->type_frags & 0x3;
		if (type == GH_RM_TYPE_NOTIF) {
			pr_info("SALAMI_GH: notif msg_id=0x%x sz=%zu\n",
				le32_to_cpu(rh->msg_id), rx_sz);
			continue;
		}
		if (type != GH_RM_TYPE_RPLY || le16_to_cpu(rh->seq) != seq ||
		    le32_to_cpu(rh->msg_id) != msg_id) {
			pr_info("SALAMI_GH: skip type=%u seq=%u msg_id=0x%x sz=%zu\n",
				type, le16_to_cpu(rh->seq),
				le32_to_cpu(rh->msg_id), rx_sz);
			continue;
		}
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

			ret = gh_rm_recv_one(rm, rx, &csz, 2000);
			if (ret)
				return ret;
			if (csz < sizeof(*rh))
				return -EPROTO;
			if ((rx[1] & 0x3) == GH_RM_TYPE_CONT &&
			    csz > sizeof(*rh) && resp_buf && copied < resp_cap) {
				size_t chunk = min(csz - sizeof(*rh),
						   resp_cap - copied);

				memcpy(resp_buf + copied, rx + sizeof(*rh), chunk);
				copied += chunk;
			}
		}
		*resp_len = copied;
		return 0;
	}
}

static void gh_log_hex(const char *tag, u32 err, const u8 *buf, size_t len)
{
	pr_info("SALAMI_GH: %s err=%u len=%zu\n", tag, err, len);
	if (len)
		print_hex_dump(KERN_INFO, "SALAMI_GH:   ", DUMP_PREFIX_OFFSET,
			       16, 1, buf, len, true);
}

static int gh_rm_probe_fn(struct platform_device *pdev)
{
	struct gh_rm_probe *rm;
	struct device_node *np = pdev->dev.of_node;
	struct device_node *vm_np;
	struct gh_hcall_res id = {};
	u8 drain[GH_MSGQ_MAX_MSG_SIZE];
	u8 buf[1024];
	u32 free_irq_start = 0, vmid = 0, rm_err = 0;
	size_t rlen = 0, dsz = 0;
	bool not_empty = false;
	int ret, drained = 0;
	u8 req4[4];

	rm = devm_kzalloc(&pdev->dev, sizeof(*rm), GFP_KERNEL);
	if (!rm)
		return -ENOMEM;
	rm->dev = &pdev->dev;
	init_waitqueue_head(&rm->rx_wq);
	platform_set_drvdata(pdev, rm);

	gh_hcall_hyp_identify(&id);
	pr_info("SALAMI_GH: HYP_IDENTIFY api=0x%llx flags=0x%llx,0x%llx,0x%llx\n",
		id.r0, id.r1, id.r2, id.r3);

	ret = of_property_read_u64_index(np, "reg", 0, &rm->tx_capid);
	if (ret)
		return dev_err_probe(&pdev->dev, ret, "missing tx capid\n");
	ret = of_property_read_u64_index(np, "reg", 1, &rm->rx_capid);
	if (ret)
		return dev_err_probe(&pdev->dev, ret, "missing rx capid\n");
	of_property_read_u32(np, "qcom,free-irq-start", &free_irq_start);

	vm_np = of_find_compatible_node(np->parent, NULL, "qcom,gunyah-vm-id-1.0");
	if (vm_np) {
		of_property_read_u32(vm_np, "qcom,vmid", &vmid);
		of_node_put(vm_np);
	}

	rm->tx_irq = platform_get_irq(pdev, 0);
	rm->rx_irq = platform_get_irq(pdev, 1);
	if (rm->tx_irq < 0 || rm->rx_irq < 0) {
		pr_err("SALAMI_GH: failed to get IRQs tx=%d rx=%d\n",
		       rm->tx_irq, rm->rx_irq);
		return rm->tx_irq < 0 ? rm->tx_irq : rm->rx_irq;
	}

	pr_info("SALAMI_GH: DT tx_cap=0x%llx rx_cap=0x%llx tx_irq=%d rx_irq=%d free_irq_start=0x%x vmid=%u\n",
		rm->tx_capid, rm->rx_capid, rm->tx_irq, rm->rx_irq,
		free_irq_start, vmid);

	ret = devm_request_irq(&pdev->dev, rm->tx_irq, gh_rm_tx_isr, 0,
			       "salami_gh_rm_tx", rm);
	if (ret)
		return dev_err_probe(&pdev->dev, ret, "request tx_irq failed\n");
	ret = devm_request_irq(&pdev->dev, rm->rx_irq, gh_rm_rx_isr, 0,
			       "salami_gh_rm_rx", rm);
	if (ret)
		return dev_err_probe(&pdev->dev, ret, "request rx_irq failed\n");

	while (drained < 8) {
		ret = gh_hcall_msgq_recv(rm->rx_capid, drain, sizeof(drain),
					 &dsz, &not_empty);
		if (ret == GH_ERROR_MSGQUEUE_EMPTY)
			break;
		pr_info("SALAMI_GH: drained[%d] gh_err=%d sz=%zu not_empty=%d\n",
			drained, ret, dsz, not_empty);
		if (ret)
			break;
		drained++;
	}

	ret = gh_rm_call(rm, GH_RM_CALL_GET_IDENT, NULL, 0, &rm_err,
			 buf, sizeof(buf), &rlen);
	if (!ret)
		gh_log_hex("RM_GET_IDENT", rm_err, buf, rlen);
	else
		pr_err("SALAMI_GH: RM_GET_IDENT failed ret=%d\n", ret);

	ret = gh_rm_call(rm, GH_RM_CALL_GET_FEATURES, NULL, 0, &rm_err,
			 buf, sizeof(buf), &rlen);
	if (!ret)
		gh_log_hex("RM_GET_FEATURES", rm_err, buf, rlen);
	else
		pr_err("SALAMI_GH: RM_GET_FEATURES failed ret=%d\n", ret);

	ret = gh_rm_call(rm, GH_RM_CALL_VM_HOST_GET_TYPE, NULL, 0, &rm_err,
			 buf, sizeof(buf), &rlen);
	if (!ret)
		gh_log_hex("RM_VM_HOST_GET_TYPE", rm_err, buf, rlen);
	else
		pr_err("SALAMI_GH: RM_VM_HOST_GET_TYPE failed ret=%d\n", ret);

	memset(req4, 0, sizeof(req4));
	*(__le16 *)req4 = cpu_to_le16(vmid ? vmid : 3);
	ret = gh_rm_call(rm, GH_RM_CALL_VM_GET_ID, req4, sizeof(req4), &rm_err,
			 buf, sizeof(buf), &rlen);
	if (!ret)
		gh_log_hex("RM_VM_GET_ID(3)", rm_err, buf, rlen);
	else
		pr_err("SALAMI_GH: RM_VM_GET_ID failed ret=%d\n", ret);

	memset(req4, 0, sizeof(req4));
	ret = gh_rm_call(rm, GH_RM_CALL_VM_ALLOCATE, req4, sizeof(req4),
			 &rm_err, buf, sizeof(buf), &rlen);
	if (!ret) {
		gh_log_hex("RM_VM_ALLOCATE", rm_err, buf, rlen);
		if (rm_err == 0 && rlen >= 4) {
			u32 alloc_vmid = le32_to_cpu(*(__le32 *)buf);

			pr_info("SALAMI_GH: ALLOCATED_VMID=%u\n", alloc_vmid);
			if (alloc_vmid > 0 && alloc_vmid <= 0xffff) {
				memset(req4, 0, sizeof(req4));
				*(__le16 *)req4 = cpu_to_le16((u16)alloc_vmid);
				ret = gh_rm_call(rm, GH_RM_CALL_VM_DEALLOCATE,
						 req4, sizeof(req4), &rm_err,
						 buf, sizeof(buf), &rlen);
				if (!ret)
					pr_info("SALAMI_GH: RM_VM_DEALLOCATE(%u) err=%u\n",
						alloc_vmid, rm_err);
				else
					pr_err("SALAMI_GH: RM_VM_DEALLOCATE(%u) failed ret=%d\n",
					       alloc_vmid, ret);
			}
		}
	} else {
		pr_err("SALAMI_GH: RM_VM_ALLOCATE failed ret=%d\n", ret);
	}

	pr_info("SALAMI_GH: DONE tx_irqs=%d rx_irqs=%d\n",
		atomic_read(&rm->tx_irqs), atomic_read(&rm->rx_irqs));
	return 0;
}

static const struct of_device_id gh_rm_of_match[] = {
	{ .compatible = "qcom,resource-manager-1-0" },
	{ }
};
MODULE_DEVICE_TABLE(of, gh_rm_of_match);

static struct platform_driver gh_rm_probe_driver = {
	.probe = gh_rm_probe_fn,
	.driver = {
		.name = "salami_gunyah_rm",
		.of_match_table = gh_rm_of_match,
	},
};
module_platform_driver(gh_rm_probe_driver);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("PHB110 Gunyah Resource Manager live diagnostic driver");
