/* SPDX-License-Identifier: GPL-2.0 */
/* Only linked into the QEMU fixture. No APR device or send operation. */
#include "qdsp6/q6apm.h"
#include "graph.inc"

static struct q6apm test_apm;
static struct audioreach_graph opened[ARRAY_SIZE(graphs)];

static int __init check_tx_graph(void)
{
	struct q6apm *apm = &test_apm;
	struct gpr_pkt *pkt;
	struct apm_cmd_header *cmd;
	const u8 *buf;
	int i, rc;

	if (!of_machine_is_compatible("linux,dummy-virt"))
		return -ENODEV;
	apm->dev = root_device_register("salami-graph-test");
	if (IS_ERR(apm->dev))
		return PTR_ERR(apm->dev);
	mutex_init(&apm->lock);
	idr_init(&apm->graph_info_idr);
	idr_init(&apm->graph_idr);
	for (i = 0; i < ARRAY_SIZE(graphs); ++i) {
		struct audioreach_graph_info *info = &graphs[i];
		int id = info->id;

		INIT_LIST_HEAD(&info->sg_list);
		rc = idr_alloc(&apm->graph_info_idr, info, id, id + 1, GFP_KERNEL);
		if (rc < 0)
			goto out;
		/* Model RX reference and microphone backend already accepted. */
		if (id == 5)
			continue;
		opened[i].id = id;
		opened[i].info = info;
		opened[i].open_result.seen = true;
		rc = idr_alloc(&apm->graph_idr, &opened[i], id, id + 1, GFP_KERNEL);
		if (rc < 0)
			goto out;
	}
	for (i = 0; i < ARRAY_SIZE(subgraphs); ++i) {
		struct audioreach_sub_graph *s = &subgraphs[i];

		INIT_LIST_HEAD(&s->container_list);
		list_add_tail(&s->node, &s->info->sg_list);
		s->info->num_sub_graphs++;
	}
	for (i = 0; i < ARRAY_SIZE(containers); ++i) {
		struct audioreach_container *c = &containers[i];

		INIT_LIST_HEAD(&c->modules_list);
		list_add_tail(&c->node, &c->sub_graph->container_list);
		c->sub_graph->num_containers++;
	}
	for (i = 0; i < ARRAY_SIZE(modules); ++i) {
		struct audioreach_module *m = &modules[i];

		list_add_tail(&m->node, &m->container->modules_list);
		m->container->num_modules++;
	}
	pkt = audioreach_alloc_graph_pkt(apm, &graphs[0]);
	if (IS_ERR(pkt)) {
		rc = PTR_ERR(pkt);
		goto out;
	}
	cmd = (void *)pkt->payload;
	buf = (const u8 *)(cmd + 1);
	rc = -EINVAL;
	if (pkt->hdr.opcode == APM_CMD_GRAPH_OPEN &&
	    pkt->hdr.pkt_size == sizeof(*pkt) + sizeof(*cmd) + cmd->payload_size &&
	    cmd->payload_size > 0 && cmd->payload_size < 8192) {
		pr_info("PHB110-TX-GRAPH bytes %u\n", cmd->payload_size);
		for (i = 0; i < cmd->payload_size; i += 48)
			pr_info("PHB110-TX-GRAPH %04d %*phN\n", i,
				min_t(int, cmd->payload_size - i, 48), buf + i);
		rc = 0;
	}
	kfree(pkt);
out:
	idr_destroy(&apm->graph_idr);
	idr_destroy(&apm->graph_info_idr);
	root_device_unregister(apm->dev);
	return rc;
}
