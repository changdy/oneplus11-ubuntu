// SPDX-License-Identifier: GPL-2.0-only
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include "salami-voice-status.h"

#define GPR_APM_MODULE_IID 1
#define GPR_DOMAIN_ID_ADSP 2
#define GPR_DOMAIN_ID_APPS 3
#define GPR_PKT_VER 0
#define GPR_PKT_HEADER_WORD_SIZE 6
#define GPR_BASIC_RSP_RESULT VOICE_BASIC_RSP
#define GFP_KERNEL 0
#define IS_ERR(p) (!(p))
#define PTR_ERR(p) (-ENOMEM)
#define kzalloc(n, f) calloc(1, (n))
#define kfree free
#define msecs_to_jiffies(n) (n)
#define init_completion(c) ((c)->done = 0)
#define complete(c) ((c)->done++)
#define wait_for_completion_timeout(c,n) ((c)->done && (n) == 300)
#define ATOMIC_INIT(i) (i)
#define atomic_set(a,i) (*(a) = (i))
#define atomic_inc_return(a) (++*(a))
typedef int atomic_t;
static int atomic_cmpxchg(int *a, int old, int val)
{
	int prev = *a;
	if (prev == old)
		*a = val;
	return prev;
}
struct completion { int done; };
struct gpr_hdr {
	u32 version:4, hdr_size:4, pkt_size:24;
	u32 dest_domain:8, src_domain:8, reserved:16;
	u32 src_port, dest_port, token, opcode;
};
struct gpr_pkt { struct gpr_hdr hdr; u32 payload[]; };
struct gpr_resp_pkt { struct gpr_hdr hdr; void *payload; int payload_size; };
typedef struct { int dev; } gpr_device_t;
typedef int (*callback)(const struct gpr_resp_pkt *, void *, int);
typedef struct { u32 id; void *priv; callback cb; } gpr_port_t;
static gpr_port_t svc;
static int mode, released;
static struct gpr_resp_pkt reply;
static u32 data[25];

static gpr_port_t *gpr_alloc_port(gpr_device_t *d, int *dev, callback cb, void *priv)
{
	assert(!svc.priv && dev == &d->dev);
	if (mode == 4)
		return NULL;
	svc = (gpr_port_t){ 12345, priv, cb };
	return &svc;
}

static void gpr_free_port_sync(gpr_port_t *p)
{
	assert(p == &svc && p->priv);
	if (mode == 2)
		p->cb(&reply, p->priv, 0);
	svc.priv = NULL;
	released++;
}

static int gpr_send_port_pkt(gpr_port_t *p, const struct gpr_pkt *pkt)
{
	const u32 *w = pkt->payload;
	struct gpr_hdr h = pkt->hdr;
	int keys = w[5] == ACTIVE_CAL_KEYS;
	int mfc = w[5] == MFC_OUTPUT_FORMAT;

	assert(h.src_port == p->id && h.dest_port == 1 && h.src_domain == 3 && h.dest_domain == 2);
	assert(h.opcode == 0x01001007 && h.token && h.hdr_size == 6 && !h.version);
	assert(h.pkt_size == (keys ? 136 : mfc ? 72 : 64) && w[3] == h.pkt_size - 40U);
	assert(!w[0] && !w[1] && !w[2] && !w[7] && w[6] == (keys ? 76 : mfc ? 16 : 4));
	for (unsigned i = keys ? 10 : 8; i < (h.pkt_size - 24U) / 4; i++)
		assert(!w[i]);
	if (mode == 3)
		return -EBUSY;
	memset(data, 0, sizeof(data));
	data[1] = w[4]; data[2] = w[5]; data[3] = w[6];
	if (keys) {
		assert(w[4] == 4 && w[9] == 8);
		data[5] = w[8]; data[6] = 8; data[7] = 3;
		data[8] = 0x08001165; data[9] = 16000;
		data[10] = 0x08001164; data[11] = 0x08001168;
		data[12] = 0x080011b5; data[13] = 0x080011ba;
	} else if (mfc) {
		data[3] = 10;
		data[5] = 16000; data[6] = 0x10010; data[7] = 3;
	} else {
		assert(w[5] == MASTER_GAIN || w[5] == MASTER_MUTE);
		data[5] = w[5] == MASTER_GAIN ? 8192 : 0;
	}
	h.src_domain = 2; h.dest_domain = 3; h.src_port = 1; h.dest_port = p->id;
	h.opcode = 0x02001000;
	reply = (struct gpr_resp_pkt){ h, data, keys ? 100 : mfc ? 36 : 28 };
	struct gpr_resp_pkt bad = reply;
	bad.hdr.token++;
	p->cb(&bad, p->priv, 0);
	bad = reply; bad.hdr.src_port++;
	p->cb(&bad, p->priv, 0);
	bad = reply; bad.hdr.dest_domain++;
	p->cb(&bad, p->priv, 0);
	if (!mode) {
		p->cb(&reply, p->priv, 0);
		data[4] = 1;
		p->cb(&reply, p->priv, 0);
	}
	return h.pkt_size;
}

#include "transport.h"

int main(void)
{
	struct voice_result result;
	gpr_device_t dev = {};
	const struct voice_query *q = queries;
	u32 keys[] = { 0, 4, ACTIVE_CAL_KEYS, 20, 0, 0x400c, 8, 1, 0x08001165, 8000 };
	u32 saved[10], basic[] = { VOICE_GET_CFG, 2 };
	u32 scalar[] = { 0, 0x41a7, MASTER_MUTE, 4, 0, 1 };

	u32 format[] = { 0, 0x4197, MFC_OUTPUT_FORMAT, 10, 0, 16000, 0x10010, 3, 0 };

	assert(sizeof(queries) / sizeof(*q) == 13);
	for (unsigned i = 0; i < 13; i++) {
		assert(!read_param(&dev, q + i, &result));
		if (i < 3)
			assert(result.present == 7 && result.rate == 16000 &&
			       result.codec == 0x08001168 && result.network == 0x080011ba);
		else if (i >= 9)
			assert(result.present == HAS_RATE && result.rate == 16000 &&
			       result.width == 16 && result.channels == 1);
		else
			assert(result.value == (i % 2 ? 0 : 8192));
	}
	for (mode = 1; mode <= 4; mode++) {
		int rc = read_param(&dev, q, &result);
		assert(rc == (mode <= 2 ? -ETIMEDOUT : mode == 3 ? -EBUSY : -ENOMEM));
	}
	assert(released == 16 && !svc.priv);
	for (unsigned n = 0; n < 30; n++)
		assert(voice_unpack(q + 9, VOICE_GET_CFG_RSP, format, n, &result));
	assert(!voice_unpack(q + 9, VOICE_GET_CFG_RSP, format, 30, &result));
	assert(!voice_unpack(q + 9, VOICE_GET_CFG_RSP, format, 32, &result));
	format[6] = 0x20010;
	assert(voice_unpack(q + 9, VOICE_GET_CFG_RSP, format, 36, &result) == -EPROTO);
	format[3] = 12;
	assert(!voice_unpack(q + 9, VOICE_GET_CFG_RSP, format, 36, &result) && result.channels == 2);
	format[5] = UINT32_MAX;
	assert(voice_unpack(q + 9, VOICE_GET_CFG_RSP, format, 36, &result) == -ENODATA);
	assert(!result.present);
	format[4] = 2;
	assert(voice_unpack(q + 9, VOICE_GET_CFG_RSP, format, 36, &result) == -EREMOTEIO);
	assert(result.error == 2 && !result.present);
	assert(voice_unpack(q, VOICE_BASIC_RSP, basic, 8, &result) == -EREMOTEIO);
	assert(result.status == 2 && !result.present);
	assert(!voice_unpack(q, VOICE_GET_CFG_RSP, keys, 40, &result));
	assert(result.present == HAS_RATE && result.rate == 8000);
	for (unsigned n = 0; n < 40; n++)
		assert(voice_unpack(q, VOICE_GET_CFG_RSP, keys, n, &result));
	for (unsigned i = 0; i < 8; i++) {
		memcpy(saved, keys, sizeof(keys));
		saved[i] = UINT32_MAX;
		assert(voice_unpack(q, VOICE_GET_CFG_RSP, saved, 40, &result));
	}
	keys[7] = 0;
	assert(!voice_unpack(q, VOICE_GET_CFG_RSP, keys, 40, &result) && !result.present);
	data[4] = 0; data[10] = data[8];
	assert(voice_unpack(q, VOICE_GET_CFG_RSP, data, 100, &result) == -EPROTO);
	memcpy(data, keys, sizeof(keys));
	data[7] = 1;
	assert(!voice_unpack(q, VOICE_GET_CFG_RSP, data, 100, &result));
	assert(result.present == HAS_RATE && result.rate == 8000);
	assert(voice_unpack(q, VOICE_GET_CFG_RSP, data, 88, &result) == -EPROTO);
	assert(!voice_unpack(q + 3, VOICE_GET_CFG_RSP, scalar, 24, &result) && result.value == 1);
	scalar[5] = 2;
	assert(voice_unpack(q + 3, VOICE_GET_CFG_RSP, scalar, 24, &result) == -EPROTO);
	printf("PASS %zu GETs, errors, timeout, late/duplicate replies, port cleanup, bounds\n",
	       sizeof(queries) / sizeof(*q));
	return 0;
}
