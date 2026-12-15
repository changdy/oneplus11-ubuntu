/* Transport fixture for the actual paired-session code compiled by test-phb110-voice-session.py. */
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define __packed __attribute__((packed))
#define __free(x)
#define guard(x) (void)
#define mutex_lock(x) ((void)(x))
#define mutex_unlock(x) ((void)(x))
#define WARN_ON(x) (x)
#define dev_get_drvdata(x) ((x)->apm)
#define snd_kcontrol_chip(x) ((x)->chip)
#define dev_info(...)
#define dev_dbg(...)
#define ARRAY_SIZE(x) (sizeof(x) / sizeof(*(x)))
#define ALIGN(x, a) (((x) + (a) - 1) & ~((a) - 1))
#define IS_ERR(x) false
#define PTR_ERR(x) (-ENOMEM)
#define GPR_HDR_SIZE 0
#define APM_CMD_HDR_SIZE 0
#define Q6APM_VCAL_MAX_TABLES 2
#define SNDRV_PCM_STREAM_PLAYBACK 0
#define SNDRV_PCM_STREAM_CAPTURE 1
enum { AR_VROLE_RX_MB, AR_VROLE_DEC, AR_VROLE_TX_MB, AR_VROLE_ENC };

struct audioreach_voice_roles { int rolecnt[4]; };
struct q6apm_vcal { int lock; unsigned ntables; struct q6apm_graph *graph; };
struct q6apm {
	int voice_lock;
	unsigned voice_open_count, voice_vsid, voice_tx_channels;
	bool voice_configured;
	struct q6apm_vcal vcal;
};
struct q6apm_graph { struct q6apm *apm; struct audioreach_voice_roles *info; };
struct device { struct q6apm *apm; struct device *parent; };
struct snd_soc_component { struct device *dev; };
struct snd_kcontrol { struct snd_soc_component *chip; };
struct snd_ctl_elem_value { union { struct { unsigned item[1]; } enumerated; } value; };
struct gpr_pkt { uint32_t words[6]; };

static int audioreach_collect_voice_roles(struct audioreach_voice_roles *info,
					  struct audioreach_voice_roles *r)
{
	*r = *info;
	return 0;
}

static struct gpr_pkt *audioreach_alloc_apm_cmd_pkt(size_t, unsigned, unsigned);
static int q6apm_send_cmd_sync(struct q6apm *, struct gpr_pkt *, unsigned);
#include "session.h"

static uint32_t pid[16], channels, refuse;
static unsigned sent;

static struct gpr_pkt *audioreach_alloc_apm_cmd_pkt(size_t size, unsigned cmd, unsigned token)
{
	static struct gpr_pkt pkt;
	assert(size == sizeof(pkt) && cmd == APM_CMD_SET_CFG && !token);
	memset(&pkt, 0, sizeof(pkt));
	return &pkt;
}

static int q6apm_send_cmd_sync(struct q6apm *apm, struct gpr_pkt *pkt, unsigned rsp)
{
	const uint32_t *w = pkt->words;
	assert(w[0] == VCPM_MODULE_INSTANCE_ID && !w[3] && w[4] == apm->voice_vsid && !rsp);
	assert(sent < ARRAY_SIZE(pid));
	pid[sent++] = w[1];
	if (w[1] == VCPM_PARAM_ID_VSID)
		assert(w[2] == 4 && w[5] == 0);
	else if (w[1] == VCPM_PARAM_ID_TX_DEV_PP_CHANNEL_INFO)
		assert(w[2] == 8 && w[5] == channels);
	else
		assert(w[1] == VCPM_PARAM_ID_VOC_PKT_LOOPBACK_DELAY && w[2] == 8 && w[5] == 100);
	return w[1] == refuse ? -ETIMEDOUT : 0;
}

int main(void)
{
	struct q6apm a = { .voice_vsid = VOICE_VSID_SUB1 };
	struct device parent = { .apm = &a }, dev = { .parent = &parent };
	struct snd_soc_component c = { &parent };
	struct snd_kcontrol k = { &c };
	struct snd_ctl_elem_value value = {};
	struct audioreach_voice_roles r = { {1, 1, 0, 0} }, t = { {0, 0, 1, 1} };
	struct q6apm_graph rx = { &a, &r }, tx = { &a, &t };
#define RX() audioreach_send_voice_config(&rx, 0, a.voice_vsid, 0, 100)
#define TX(n) audioreach_send_voice_config(&tx, 1, a.voice_vsid, (n), 100)
	value.value.enumerated.item[0] = 3;
	assert(q6apm_voice_tx_put(&k, &value) == -EINVAL);
	a.voice_open_count = 2;
	channels = 2;
	assert(!RX() && !TX(2) && sent == 3 && !a.voice_configured);
	q6apm_voice_release(&dev);
	q6apm_voice_release(&dev);
	for (channels = 1; channels <= 2; channels++) {
		sent = 0;
		value.value.enumerated.item[0] = channels;
		assert(q6apm_voice_tx_put(&k, &value) == 1);
		assert(q6apm_voice_tx_put(&k, &value) == 0);
		a.voice_open_count = 2;
		assert(q6apm_voice_tx_put(&k, &value) == -EBUSY);
		a.vcal.graph = &tx;
		a.vcal.ntables = 1;
		assert(RX() == -EIO && !sent);
		a.vcal.ntables = 2;
		refuse = VCPM_PARAM_ID_TX_DEV_PP_CHANNEL_INFO;
		assert(RX() == -ETIMEDOUT && !a.voice_configured && sent == 2);
		refuse = 0;
		assert(!RX() && sent == 4 && a.voice_configured);
		assert(pid[2] == VCPM_PARAM_ID_VSID && pid[3] == VCPM_PARAM_ID_TX_DEV_PP_CHANNEL_INFO);
		t.rolecnt[AR_VROLE_ENC] = 0;
		assert(TX(channels) == -EINVAL);
		t.rolecnt[AR_VROLE_ENC] = 1;
		assert(TX(3 - channels) == -EINVAL);
		assert(!TX(channels) && !RX() && sent == 4);
		q6apm_voice_release(&dev);
		assert(!a.voice_configured);
		a.vcal.graph = NULL;
		a.vcal.ntables = 0;
		assert(!RX() && sent == 5 && pid[4] == VCPM_PARAM_ID_VSID);
		q6apm_voice_release(&dev);
	}
	a.voice_vsid = VOICE_VSID_LB_SUB1;
	a.voice_open_count = 2;
	a.vcal.graph = &tx;
	a.vcal.ntables = 2;
	channels = 2;
	sent = 0;
	refuse = VCPM_PARAM_ID_VSID;
	assert(TX(2) == -ETIMEDOUT && sent == 1 && !a.voice_configured);
	refuse = 0;
	assert(!TX(2) && !RX() && sent == 4 && pid[3] == VCPM_PARAM_ID_VOC_PKT_LOOPBACK_DELAY);
	puts("PASS VCPM packet alignment, RX/TX order, mono and stereo, retry, graph checks, teardown, loopback");
	return 0;
}
