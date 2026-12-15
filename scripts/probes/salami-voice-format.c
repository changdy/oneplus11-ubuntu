// SPDX-License-Identifier: GPL-2.0-only
// Single PHB110 trial, loaded by the selected voice process before TX prepare.
// No device nodes, hooks, persistent calibration changes or access to samples.
#include <linux/completion.h>
#include <linux/device.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/slab.h>
#include <linux/soc/qcom/apr.h>
#include <dt-bindings/soc/qcom,gpr.h>

static unsigned int rate;
module_param(rate, uint, 0);
MODULE_PARM_DESC(rate, "Confirmed QMI speech encoder rate for this call");
static bool aux_only;
module_param(aux_only, bool, 0);
MODULE_PARM_DESC(aux_only, "Set only the test input after PCM 3 prepare");

#define SET_FORMAT_CMD 0x01001006
#define MFC_OUT 0x08001024
#define FORMAT_TOKEN 0x53464d31

struct format_request {
	struct completion done;
	atomic_t claimed;
	u32 port;
	int rc;
};

static int format_reply(const struct gpr_resp_pkt *p, void *priv, int op)
{
	struct format_request *req = priv;
	const u32 *w = p->payload;

	if (p->hdr.token != FORMAT_TOKEN || p->hdr.dest_port != req->port ||
	    p->hdr.src_port != GPR_APM_MODULE_IID ||
	    p->hdr.src_domain != GPR_DOMAIN_ID_ADSP ||
	    p->hdr.dest_domain != GPR_DOMAIN_ID_APPS ||
	    p->hdr.opcode != GPR_BASIC_RSP_RESULT || !w ||
	    p->payload_size != 8 || w[0] != SET_FORMAT_CMD)
		return 0;
	if (atomic_cmpxchg(&req->claimed, 0, 1))
		return 0;
	req->rc = w[1] ? -EREMOTEIO : 0;
	complete(&req->done);
	return 0;
}

static int apply_format(gpr_device_t *gdev, u32 hz, bool auxiliary)
{
	/* 400c main and reference, 400d auxiliary and tone branch. */
	static const u32 ids[] = { 0x4197, 0x4198, 0x458b, 0x4288 };
	unsigned int count = auxiliary ? 1 : ARRAY_SIZE(ids);
	struct format_request req = {};
	struct gpr_pkt *pkt;
	gpr_port_t *port;
	unsigned int i;
	int rc;

	if (hz != 8000 && hz != 16000 && hz != 32000 && hz != 48000)
		return -EINVAL;
	init_completion(&req.done);
	atomic_set(&req.claimed, 0);
	pkt = kzalloc(sizeof(*pkt) + 16 + 32 * count, GFP_KERNEL);
	if (!pkt)
		return -ENOMEM;
	port = gpr_alloc_port(gdev, &gdev->dev, format_reply, &req);
	if (IS_ERR(port)) {
		kfree(pkt);
		return PTR_ERR(port);
	}
	req.port = port->id;
	pkt->hdr.version = GPR_PKT_VER;
	pkt->hdr.hdr_size = GPR_PKT_HEADER_WORD_SIZE;
	pkt->hdr.pkt_size = sizeof(*pkt) + 16 + 32 * count;
	pkt->hdr.src_domain = GPR_DOMAIN_ID_APPS;
	pkt->hdr.dest_domain = GPR_DOMAIN_ID_ADSP;
	pkt->hdr.src_port = req.port;
	pkt->hdr.dest_port = GPR_APM_MODULE_IID;
	pkt->hdr.token = FORMAT_TOKEN;
	pkt->hdr.opcode = SET_FORMAT_CMD;
	pkt->payload[3] = 32 * count;
	for (i = 0; i < count; i++) {
		u32 *w = pkt->payload + 4 + 8 * i;

		w[0] = auxiliary ? 0x458b : ids[i];
		w[1] = MFC_OUT;
		w[2] = 10; /* VCPM payload, pad to 8 outside param_size */
		w[4] = hz;
		w[5] = 16 | (1U << 16);
		w[6] = 3; /* PCM_CHANNEL_FC */
	}
	rc = gpr_send_port_pkt(port, pkt);
	if (rc >= 0)
		rc = wait_for_completion_timeout(&req.done, msecs_to_jiffies(300)) ?
			req.rc : -ETIMEDOUT;
	gpr_free_port_sync(port);
	kfree(pkt);
	return rc;
}

static int __init format_init(void)
{
	struct device_node *np;
	struct device *dev;
	gpr_device_t *gdev;
	int rc = -ENODEV;

	if (!of_machine_is_compatible("oneplus,salami")) {
		pr_info("salami-voice-format: unsupported board\n");
		return -ENODEV;
	}
	np = of_find_compatible_node(NULL, NULL, "qcom,q6apm");
	if (!np)
		return -ENODEV;
	dev = bus_find_device_by_of_node(&aprbus, np);
	of_node_put(np);
	if (!dev)
		return -ENODEV;
	if (!device_trylock(dev)) {
		rc = -EBUSY;
		goto put;
	}
	gdev = to_apr_device(dev);
	if (device_is_registered(dev) && device_is_bound(dev) &&
	    !strcmp(dev_driver_string(dev), "qcom-apm") &&
	    gdev->svc_id == GPR_APM_MODULE_IID && gdev->domain_id == GPR_DOMAIN_ID_ADSP &&
	    dev->parent && dev_get_drvdata(dev->parent)) {
		rc = apply_format(gdev, rate, aux_only);
		pr_info("salami-voice-format: %s mono %u result %d\n",
			aux_only ? "aux" : "TX", rate, rc);
	}
	device_unlock(dev);
put:
	put_device(dev);
	return rc;
}

static void __exit format_exit(void)
{
	/* No resources remain. Closing the voice graphs drops their configuration. */
}
module_init(format_init);
module_exit(format_exit);
MODULE_DESCRIPTION("PHB110 one-call TX converter format trial");
MODULE_LICENSE("GPL");
