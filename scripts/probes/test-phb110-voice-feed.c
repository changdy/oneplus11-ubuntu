// SPDX-License-Identifier: GPL-2.0-only
// Compile the actual trial's gate, ALSA ack and write callback with a fake DSP.
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

#define BIT(n) (1U << (n))
#define guard(lock) (void)
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x,y) ((x)=(y))
#define atomic_inc(x) (++*(x))
#define SNDRV_PCM_STREAM_PLAYBACK 0
#define APM_CLIENT_EVENT_DATA_WRITE_DONE 1
#define APM_CLIENT_EVENT_WATERMARK_EVENT 2
#define APM_CLIENT_EVENT_DATA_READ_DONE 3
#define APM_CLIENT_EVENT_CMD_EOS_DONE 4
#define Q6APM_STREAM_RUNNING 2
#define Q6APM_STREAM_STOPPED 1
#define NO_TIMESTAMP 0xff00
#define dev_err(...) ((void)0)
#define q6apm_is_graph_in_push_pull_mode(g) false
#define snd_soc_component_get_drvdata(c) ((c)->data)
#define capable(cap) allowed
#define task_pid(t) caller
#define q6apm_read(g) abort()
#include <stdlib.h>

typedef uint64_t u64;
typedef unsigned long snd_pcm_uframes_t;
struct mutex { int dummy; };
struct pid { int refs; };
struct data_cmd_rsp_wr_sh_mem_ep_data_buffer_done_v2 { int status; };
struct snd_soc_component { struct q6apm_dai_data *data; };
struct control { unsigned long appl_ptr; };
struct snd_pcm_runtime { struct control *control; unsigned long period_size; void *private_data; };
struct snd_pcm_substream { int stream; struct pid *pid; struct snd_pcm_runtime *runtime; };
struct q6apm_dai_rtd {
	struct snd_pcm_substream *substream;
	bool voice, tx_test, test_failed;
	unsigned int test_done, test_periods, state, pcm_count;
	uint32_t vsid;
	u64 test_epoch, queue_ptr;
	void *graph;
};
static struct pid *caller;
static bool allowed = true;
static int sent, elapsed, write_error;
static struct pid *get_pid(struct pid *p) { if (p) p->refs++; return p; }
static void put_pid(struct pid *p) { if (p) assert(p->refs-- > 0); }
static void snd_pcm_period_elapsed(struct snd_pcm_substream *s) { elapsed++; }
static int q6apm_write_async(void *g, unsigned int n, int a, int b, int flags)
{
	assert(n == 1920 && !a && !b && flags == NO_TIMESTAMP);
	if (write_error)
		return -EIO;
	sent++;
	return 24;
}

#include "feed.h"

int main(void)
{
	struct pid mine = {}, other = {};
	struct q6apm_dai_data d = {};
	struct snd_soc_component c = { &d };
	struct snd_pcm_substream p = { 0, &mine, NULL }, m = { 1, &other, NULL };
	struct q6apm_dai_rtd rx = { .substream = &p, .voice = true, .vsid = VOICE_VSID_SUB1 };
	struct q6apm_dai_rtd tx = { .substream = &m, .voice = true, .vsid = VOICE_VSID_SUB1 };
	struct q6apm_dai_rtd feed = { .tx_test = true, .pcm_count = 1920 };
	struct q6apm_dai_rtd stale;
	struct control ctl = {};
	struct snd_pcm_runtime runtime = { &ctl, 480, &feed };
	struct snd_pcm_substream source = { 0, &mine, &runtime };
	struct data_cmd_rsp_wr_sh_mem_ep_data_buffer_done_v2 done = {};

	caller = &mine;
	feed.substream = &source;
	assert(salami_test_check(&d, &feed, true) == -EPERM);
	salami_voice_opened(&d, 0, true);
	salami_voice_running(&d, &rx, true);
	assert(salami_test_check(&d, &feed, true) == -EPERM);
	salami_voice_opened(&d, 1, true);
	salami_voice_running(&d, &tx, true);
	assert(salami_test_check(&d, &feed, true) == -EPERM);
	salami_voice_running(&d, &tx, false);
	m.pid = &mine;
	tx.vsid = 0;
	salami_voice_running(&d, &tx, true);
	assert(salami_test_check(&d, &feed, true) == -EPERM);
	tx.vsid = VOICE_VSID_SUB1;
	salami_voice_running(&d, &tx, true);
	allowed = false;
	assert(salami_test_check(&d, &feed, true) == -EPERM);
	allowed = true;
	assert(!salami_test_check(&d, &feed, true));
	assert(salami_test_check(&d, &feed, true) == -EBUSY);
	caller = &other;
	ctl.appl_ptr = 480;
	assert(q6apm_dai_ack(&c, &source) == -EPERM && !sent);
	caller = &mine;
	write_error = 1;
	assert(q6apm_dai_ack(&c, &source) == -EIO && !sent && !feed.test_periods);
	write_error = 0;
	for (int i = 0; i < 200; i++) {
		ctl.appl_ptr = 480 * (i + 1);
		assert(q6apm_dai_ack(&c, &source) >= 0);
		event_handler(APM_CLIENT_EVENT_DATA_WRITE_DONE, i % 8, &done, &feed);
		assert(salami_test_position(feed.test_done, 8, 480) == ((i + 1u) * 480) % 3840);
		if (i == 191) {
			/* 192 write-done notifications leave no frame pending at drain. */
			assert(ctl.appl_ptr == 92160 && feed.test_done == feed.test_periods);
			assert(!salami_test_position(feed.test_done, 8, 480));
			puts("PASS all 192 playback periods returned, zero queued frames at wrap");
		}
	}
	assert(sent == 200 && elapsed == 200 && feed.test_done == 200);
	ctl.appl_ptr += 480;
	assert(q6apm_dai_ack(&c, &source) == -EPIPE && sent == 200);
	done.status = 1;
	event_handler(APM_CLIENT_EVENT_DATA_WRITE_DONE, 0, &done, &feed);
	assert(feed.test_failed && feed.test_done == 200);
	assert(salami_test_check(&d, &feed, false) == -EPIPE);
	feed.test_failed = false;
	stale = feed;
	salami_voice_running(&d, &rx, false);
	assert(salami_test_check(&d, &feed, false) == -EPERM);
	salami_voice_running(&d, &tx, false);
	salami_voice_running(&d, &rx, true);
	salami_voice_running(&d, &tx, true);
	assert(salami_test_check(&d, &feed, false) == -EPIPE);
	assert(salami_test_check(&d, &feed, true) == -EBUSY);
	for (int i = 0; i < 2; i++) {
		salami_voice_running(&d, &tx, false);
		salami_voice_running(&d, &rx, false);
		salami_voice_opened(&d, 1, false);
		assert(d.test_used);
		salami_voice_opened(&d, 0, false);
		assert(!d.test_used && !mine.refs && !other.refs);
		if (i) break;
		salami_voice_opened(&d, 0, true);
		salami_voice_opened(&d, 1, true);
		salami_voice_running(&d, &rx, true);
		salami_voice_running(&d, &tx, true);
		assert(!salami_test_check(&d, &feed, true));
		assert(salami_test_check(&d, &stale, false) == -EPIPE);
	}
	puts("PASS driver gate, owner, one per pair, suspend, 200-period cap, DSP error, teardown and stale fd");
	return 0;
}
