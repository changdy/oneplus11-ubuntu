/* SPDX-License-Identifier: GPL-2.0-only */
/* Produce the exact control block for byte comparison with COS15 by the Python harness. */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define __packed __attribute__((packed))
#define struct_size(p, field, n) (sizeof(*(p)) + sizeof((p)->field[0]) * (n))
#define ALIGN(x, a) (((x) + (a) - 1) & ~((size_t)(a) - 1))
struct audioreach_graph_info {
	uint32_t id;
	uint32_t instance;
	int matches;
};

static int audioreach_count_module(const struct audioreach_graph_info *info,
				   uint32_t id, uint32_t *iid)
{
	assert(id == 0x0700105a);
	*iid = info->instance;
	return info->matches;
}

#include "drift.h"

static void packet(struct audioreach_graph_info info, struct audioreach_ctrl_link link,
		   int expected, int emit)
{
	struct apm_ctrl_link_list_params *clp;
	int count = salami_ctrl_link_count(&info, &link);
	size_t bytes = APM_CTRL_LINK_PSIZE(clp, count);
	unsigned char *data;

	assert(count == expected);
	assert(bytes == (expected == 1 ? 72 : 168));
	data = calloc(1, bytes + 8);
	assert(data);
	memset(data + bytes, 0xa5, 8);
	clp = (void *)data;
	salami_pack_ctrl_links(clp, &link, count);
	assert(clp->num_ctrl_link_cfg == (uint32_t)count);
	assert(clp->param_data.param_size == bytes - 20);
	assert(!clp->param_data.error_code);
	assert(clp->link_obj[0].intent_id == 0x08001089);
	assert(clp->link_obj[0].peer_1_mod_iid == link.peer_1_iid);
	assert(clp->link_obj[0].peer_2_mod_ctrl_port_id == link.peer_2_port);
	for (size_t i = bytes - 4; i < bytes + 8; ++i)
		assert(data[i] == (i < bytes ? 0 : 0xa5));
	if (emit)
		assert(fwrite(data, 1, bytes, stdout) == bytes);
	free(data);
}

int main(void)
{
	struct audioreach_graph_info info = {5, 0x4199, 1};
	struct audioreach_ctrl_link link = {
		"TX", 0x6090, AR_CTRL_PORT_TX_ENDPOINT, 0x41b0, AR_CTRL_PORT_TX_MAILBOX
	};
	struct audioreach_ctrl_link rx = {
		"RX", 0x41b1, AR_CTRL_PORT_RX_MAILBOX, 0x60a2, AR_CTRL_PORT_RX_ENDPOINT
	};

	packet(info, link, 3, 1);
	packet(info, rx, 1, 0);
	info.id = 4;
	packet(info, link, 1, 0);
	info.id = 5;
	info.matches = 0;
	packet(info, link, 1, 0);
	info.matches = 2;
	packet(info, link, 1, 0);
	info.matches = 1;
	info.instance = 0x41e3;
	packet(info, link, 1, 0);
	info.instance = 0x4199;
	link.peer_1_iid = 0x43af;
	packet(info, link, 1, 0);
	link.peer_1_iid = 0x6090;
	link.peer_2_iid++;
	packet(info, link, 1, 0);
	link.peer_2_iid--;
	link.peer_1_port++;
	packet(info, link, 1, 0);
	return 0;
}
