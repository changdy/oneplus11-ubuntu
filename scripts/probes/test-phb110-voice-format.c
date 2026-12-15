// SPDX-License-Identifier: GPL-2.0-only
// GPR types and allocation stubs are shared with test-phb110-voice-status.c.
#include "gpr-stubs.h"
#include <stdbool.h>
#define ARRAY_SIZE(x) (sizeof(x) / sizeof(*(x)))
static u32 hz;
static int aux;
static int gpr_send_port_pkt(gpr_port_t *p, const struct gpr_pkt *pkt)
{
	static const u32 ids[] = { 0x4197, 0x4198, 0x458b, 0x4288 };
	struct gpr_hdr h = pkt->hdr;
	const u32 *w = pkt->payload;
	assert(h.src_port == p->id && h.dest_port == 1 && h.src_domain == 3 && h.dest_domain == 2);
	assert(h.opcode == 0x01001006 && h.token && h.hdr_size == 6 && !h.version);
	assert(h.pkt_size == (aux ? 72 : 168) && !w[0] && !w[1] && !w[2] && w[3] == (aux ? 32 : 128));
	for (int i = 0; i < (aux ? 1 : 4); ++i) {
		w += i ? 8 : 4;
		assert(w[0] == (aux ? 0x458b : ids[i]) && w[1] == 0x08001024 && w[2] == 10 && w[3] == 0);
		assert(w[4] == hz && w[5] == 0x10010 && w[6] == 3 && !w[7]);
	}
	if (mode == 3)
		return -EBUSY;
	data[0] = h.opcode;
	data[1] = mode == 5;
	h.src_domain = 2; h.dest_domain = 3; h.src_port = 1; h.dest_port = p->id;
	h.opcode = GPR_BASIC_RSP_RESULT;
	reply = (struct gpr_resp_pkt){ h, data, 8 };
	struct gpr_resp_pkt bad = reply;
	bad.hdr.token++;
	p->cb(&bad, p->priv, 0);
	bad = reply; bad.payload_size = 4;
	p->cb(&bad, p->priv, 0);
	bad = reply; bad.hdr.dest_port++;
	p->cb(&bad, p->priv, 0);
	data[0]++;
	p->cb(&reply, p->priv, 0);
	data[0]--;
	if (mode == 0 || mode == 5) {
		p->cb(&reply, p->priv, 0);
		data[1] ^= 1;
		p->cb(&reply, p->priv, 0);
	}
	return h.pkt_size;
}

#include "format-wire.h"

int main(void)
{
	gpr_device_t d = {};
	int expected[] = { 0, -ETIMEDOUT, -ETIMEDOUT, -EBUSY, -ENOMEM, -EREMOTEIO };
	u32 rates[] = { 8000, 16000, 32000, 48000 };

	assert(apply_format(&d, 0, false) == -EINVAL);
	assert(apply_format(&d, 44100, true) == -EINVAL);
	assert(apply_format(&d, UINT32_MAX, false) == -EINVAL);
	assert(!released);
	for (aux = 0; aux <= 1; ++aux)
	for (unsigned i = 0; i < ARRAY_SIZE(rates); ++i) {
		hz = rates[i];
		for (mode = 0; mode < (int)ARRAY_SIZE(expected); ++mode) {
			int before = released;
			assert(apply_format(&d, hz, aux) == expected[mode]);
			assert(!svc.priv && released == before + (mode != 4));
		}
	}
	puts("PASS four rate-keyed MFC commands, bad rate, reply checks, DSP error, timeout, late ACK, cleanup");
	return 0;
}
