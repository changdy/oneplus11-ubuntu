/* SPDX-License-Identifier: GPL-2.0-only */
/* PHB110, little-endian, in-band APM GET_CFG. No generic packet interface. */
#ifndef SALAMI_VOICE_STATUS_H
#define SALAMI_VOICE_STATUS_H
#ifdef __KERNEL__
#include <linux/errno.h>
#include <linux/string.h>
#include <linux/types.h>
#else
#include <errno.h>
#include <stdint.h>
#include <string.h>
typedef uint32_t u32;
#endif

#define VOICE_GET_CFG		0x01001007
#define VOICE_GET_CFG_RSP	0x02001000
#define VOICE_BASIC_RSP		0x02001005
#define ACTIVE_CAL_KEYS		0x080011c1
#define MASTER_GAIN		0x08001035
#define MASTER_MUTE		0x08001036
#define MFC_OUTPUT_FORMAT	0x08001024
#define MFC_BYTES		16 /* format header plus up to four u16 channel types */
#define MAX_PAIRS		8
#define KEY_BYTES		(12 + 8 * MAX_PAIRS)

struct voice_query {
	u32 iid, pid, sg;
};

static const struct voice_query queries[] = {
	{ 4, ACTIVE_CAL_KEYS, 0x400c },
	{ 4, ACTIVE_CAL_KEYS, 0x400d },
	{ 4, ACTIVE_CAL_KEYS, 0x400b },
	{ 0x41a7, MASTER_MUTE, 0 }, { 0x41a7, MASTER_GAIN, 0 },
	{ 0x455e, MASTER_MUTE, 0 }, { 0x455e, MASTER_GAIN, 0 },
	{ 0x41aa, MASTER_MUTE, 0 }, { 0x41aa, MASTER_GAIN, 0 },
	/* Mic, RX reference, auxiliary playback and in-call tone converter. */
	{ 0x4197, MFC_OUTPUT_FORMAT, 0 }, { 0x4198, MFC_OUTPUT_FORMAT, 0 },
	{ 0x458b, MFC_OUTPUT_FORMAT, 0 }, { 0x4288, MFC_OUTPUT_FORMAT, 0 },
};

struct voice_result {
	u32 status, error, value, count;
	u32 codec, rate, network;
	u32 width, channels;
	unsigned int present;
};

#define HAS_CODEC	1
#define HAS_RATE	2
#define HAS_NETWORK	4

/* 16-byte command + 16-byte parameter + padded key buffer or scalar. */
#define VOICE_MAX_REQUEST	(32 + KEY_BYTES + 4)

static inline unsigned int voice_pack(const struct voice_query *q, u32 *w)
{
	unsigned int size = q->sg ? KEY_BYTES : q->pid == MFC_OUTPUT_FORMAT ? MFC_BYTES : 4;
	unsigned int bytes = 32 + ((size + 7) & ~7U);

	memset(w, 0, bytes);
	w[3] = bytes - 16;
	w[4] = q->iid;
	w[5] = q->pid;
	w[6] = size;
	if (q->sg) {
		w[8] = q->sg;
		w[9] = MAX_PAIRS;
	}
	return bytes;
}

/* Only accept a single response parameter. A failed GET never means zero gain. */
static inline int voice_unpack(const struct voice_query *q, u32 opcode,
			       const u32 *w, unsigned int bytes, struct voice_result *r)
{
	unsigned int i, j, size;

	memset(r, 0, sizeof(*r));
	if (!w || bytes < 4 || (bytes % 4 && q->pid != MFC_OUTPUT_FORMAT))
		return -EPROTO;
	if (opcode == VOICE_BASIC_RSP) {
		if (bytes != 8 || w[0] != VOICE_GET_CFG || !w[1])
			return -EPROTO;
		r->status = w[1];
		return -EREMOTEIO;
	}
	if (opcode != VOICE_GET_CFG_RSP)
		return -EPROTO;
	r->status = w[0];
	if (bytes == 4 && r->status)
		return -EREMOTEIO;
	if (bytes < 20 || w[1] != q->iid || w[2] != q->pid)
		return -EPROTO;
	r->error = w[4];
	if (r->status || r->error)
		return -EREMOTEIO;
	size = w[3];
	/* A mono MFC returns a 10-byte format, followed by optional padding.
	 * Read only the aligned rate and bit-width/channel-count words.
	 */
	if (q->pid == MFC_OUTPUT_FORMAT) {
		u32 channels;

		if (size < 8 || size > MFC_BYTES || bytes < 20 + size ||
		    (bytes != 20 + size && bytes != 20 + ((size + 3) & ~3U) &&
		     bytes != 20 + MFC_BYTES))
			return -EPROTO;
		channels = w[6] >> 16;
		if (!channels || channels == 0xffff || !w[5] || w[5] == 0xffffffff)
			return -ENODATA;
		if (channels > 4 || size != 8 + 2 * channels)
			return -EPROTO;
		r->rate = w[5];
		r->width = w[6] & 0xffff;
		r->channels = channels;
		r->present = HAS_RATE;
		return 0;
	}
	/* spf_svc_alloc_rsp_payload reserves the whole requested buffer even
	 * when a service shortens param_size to the key pairs actually used.
	 */
	if (size > KEY_BYTES || size % 4 || bytes < 20 + size ||
	    (bytes != 20 + size && bytes != 20 + ((size + 7) & ~7U) &&
	     !(q->sg && bytes == 20 + KEY_BYTES + 4)))
		return -EPROTO;
	if (!q->sg) {
		if (size != 4 || w[5] > (q->pid == MASTER_MUTE ? 1 : 0xffff))
			return -EPROTO;
		r->value = w[5];
		return 0;
	}
	if (size < 12 || w[5] != q->sg || w[6] > MAX_PAIRS ||
	    w[7] > w[6] || 12 + 8 * w[7] > size)
		return -EPROTO;
	r->count = w[7];
	for (i = 0; i < r->count; i++) {
		u32 key = w[8 + i * 2], value = w[9 + i * 2];

		for (j = 0; j < i; j++)
			if (key == w[8 + j * 2])
				return -EPROTO;
		switch (key) {
		case 0x08001164:
			r->codec = value;
			r->present |= HAS_CODEC;
			break;
		case 0x08001165:
			r->rate = value;
			r->present |= HAS_RATE;
			break;
		case 0x080011b5:
			r->network = value;
			r->present |= HAS_NETWORK;
			break;
		}
	}
	return 0;
}
#endif
