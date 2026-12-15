// SPDX-License-Identifier: GPL-2.0-only
// Temporary PHB110 diagnostic. No requests on load and no stream access.
#include <linux/capability.h>
#include <linux/completion.h>
#include <linux/debugfs.h>
#include <linux/device.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/seq_file.h>
#include <linux/slab.h>
#include <linux/soc/qcom/apr.h>
#include <dt-bindings/soc/qcom,gpr.h>
#include "salami-voice-status.h"

static struct dentry *status_file;
static DEFINE_MUTEX(snapshot_lock);
static atomic_t token = ATOMIC_INIT(0);

struct transaction {
	struct completion done;
	const struct voice_query *query;
	struct voice_result result;
	atomic_t claimed;
	u32 port, token;
	int rc;
};

static int receive(const struct gpr_resp_pkt *p, void *priv, int op)
{
	struct transaction *t = priv;

	if (p->hdr.token != t->token || p->hdr.dest_port != t->port ||
	    p->hdr.src_port != GPR_APM_MODULE_IID ||
	    p->hdr.src_domain != GPR_DOMAIN_ID_ADSP ||
	    p->hdr.dest_domain != GPR_DOMAIN_ID_APPS ||
	    (p->hdr.opcode != VOICE_GET_CFG_RSP && p->hdr.opcode != GPR_BASIC_RSP_RESULT))
		return 0;
	if (atomic_cmpxchg(&t->claimed, 0, 1))
		return 0;
	t->rc = voice_unpack(t->query, p->hdr.opcode, p->payload, p->payload_size, &t->result);
	complete(&t->done);
	return 0;
}

static int read_param(gpr_device_t *gdev, const struct voice_query *q, struct voice_result *r)
{
	struct transaction t = { .query = q, .token = atomic_inc_return(&token) };
	struct gpr_pkt *pkt;
	gpr_port_t *port;
	int rc;

	init_completion(&t.done);
	atomic_set(&t.claimed, 0);
	pkt = kzalloc(sizeof(*pkt) + VOICE_MAX_REQUEST, GFP_KERNEL);
	if (!pkt)
		return -ENOMEM;
	port = gpr_alloc_port(gdev, &gdev->dev, receive, &t);
	if (IS_ERR(port)) {
		kfree(pkt);
		return PTR_ERR(port);
	}
	t.port = port->id;
	pkt->hdr.version = GPR_PKT_VER;
	pkt->hdr.hdr_size = GPR_PKT_HEADER_WORD_SIZE;
	pkt->hdr.pkt_size = sizeof(*pkt) + voice_pack(q, pkt->payload);
	pkt->hdr.src_domain = GPR_DOMAIN_ID_APPS;
	pkt->hdr.dest_domain = GPR_DOMAIN_ID_ADSP;
	pkt->hdr.src_port = t.port;
	pkt->hdr.dest_port = GPR_APM_MODULE_IID;
	pkt->hdr.token = t.token;
	pkt->hdr.opcode = VOICE_GET_CFG;
	rc = gpr_send_port_pkt(port, pkt);
	if (rc >= 0) {
		rc = wait_for_completion_timeout(&t.done, msecs_to_jiffies(300)) ?
			t.rc : -ETIMEDOUT;
	}
	/* The router may have looked up our callback just before timeout. */
	gpr_free_port_sync(port);
	kfree(pkt);
	*r = t.result;
	return rc;
}

static int voice_status_show(struct seq_file *s, void *unused)
{
	struct device_node *np;
	struct device *dev;
	gpr_device_t *gdev;
	unsigned int i;
	int rc = -ENODEV;

	if (!capable(CAP_SYS_ADMIN))
		return -EPERM;
	if (!mutex_trylock(&snapshot_lock))
		return -EBUSY;
	np = of_find_compatible_node(NULL, NULL, "qcom,q6apm");
	if (!np)
		goto out;
	dev = bus_find_device_by_of_node(&aprbus, np);
	of_node_put(np);
	if (!dev)
		goto out;
	if (!device_trylock(dev)) {
		rc = -EBUSY;
		goto put;
	}
	gdev = to_apr_device(dev);
	if (!device_is_registered(dev) || !device_is_bound(dev) ||
	    strcmp(dev_driver_string(dev), "qcom-apm") ||
	    gdev->svc_id != GPR_APM_MODULE_IID || gdev->domain_id != GPR_DOMAIN_ID_ADSP ||
	    !dev->parent || !dev_get_drvdata(dev->parent))
		goto unlock;
	for (i = 0; i < ARRAY_SIZE(queries); i++) {
		const struct voice_query *q = &queries[i];
		struct voice_result r = {};
		int err = read_param(gdev, q, &r);

		seq_printf(s, "iid=%04x pid=%08x sg=%04x", q->iid, q->pid, q->sg);
		if (err) {
			seq_printf(s, " unavailable=%d status=%u error=%u\n", err, r.status, r.error);
			/* An unconnected auxiliary MFC may have no negotiated format. */
			if (err != -EREMOTEIO && !(q->pid == MFC_OUTPUT_FORMAT && err == -ENODATA))
				break;
			continue;
		}
		if (q->pid == MFC_OUTPUT_FORMAT) {
			seq_printf(s, " mfc_output_rate=%u bits=%u channels=%u\n",
				   r.rate, r.width, r.channels);
			continue;
		}
		if (!q->sg) {
			seq_printf(s, " %s=%u\n", q->pid == MASTER_MUTE ? "mute" : "gain_q13",
				   r.value);
			continue;
		}
		seq_printf(s, " keys=%u", r.count);
		if (r.present & HAS_CODEC)
			seq_printf(s, " codec=%08x", r.codec);
		if (r.present & HAS_RATE)
			seq_printf(s, " rate=%u", r.rate);
		if (r.present & HAS_NETWORK)
			seq_printf(s, " network=%08x", r.network);
		seq_putc(s, '\n');
	}
	rc = 0;
unlock:
	device_unlock(dev);
put:
	put_device(dev);
out:
	mutex_unlock(&snapshot_lock);
	return rc;
}
DEFINE_SHOW_ATTRIBUTE(voice_status);

static int __init voice_status_init(void)
{
	if (!of_machine_is_compatible("oneplus,salami")) {
		pr_info("salami-voice-status: unsupported board\n");
		return -ENODEV;
	}
	status_file = debugfs_create_file("salami_voice_status", 0400, NULL, NULL,
					  &voice_status_fops);
	return PTR_ERR_OR_ZERO(status_file);
}

static void __exit voice_status_exit(void)
{
	debugfs_remove(status_file);
}
module_init(voice_status_init);
module_exit(voice_status_exit);
MODULE_DESCRIPTION("PHB110 read-only active voice calibration and TX volume snapshot");
MODULE_LICENSE("GPL");
