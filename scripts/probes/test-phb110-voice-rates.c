// SPDX-License-Identifier: GPL-2.0
/* QEMU only. Use the boot kernel's real ASoC intersection on two private DAIs. */
#include <linux/module.h>
#include <sound/soc.h>
#include <uapi/sound/asoc.h>
#ifdef CHECK_TX_GRAPH
#include "test-phb110-voice-graph.h"
#endif

static const u8 test_pcm[] = {
#include "test-pcm.inc"
};

static struct snd_soc_dai_driver cpu, dummy = {
	.playback = {
		.channels_min = 1, .channels_max = 384,
		.rates = SNDRV_PCM_RATE_CONTINUOUS,
		.rate_min = 5512, .rate_max = 768000,
		.formats = SNDRV_PCM_FMTBIT_S16_LE,
	},
};
static struct snd_soc_dai a = { .driver = &cpu }, b = { .driver = &dummy };
static struct snd_soc_dai *dais[] = { &a, &b };
static struct snd_soc_dai_link link = { .num_cpus = 1, .num_codecs = 1 };
static struct snd_soc_pcm_runtime rtd = { .dai_link = &link, .dais = dais };

static int __init test_rates(void)
{
	const struct snd_soc_tplg_pcm *pcm = (const void *)test_pcm;
	const struct snd_soc_tplg_stream_caps *caps = &pcm->caps[0];
	struct snd_soc_pcm_stream *p = &cpu.playback;
	struct snd_pcm_hardware hw = {};

	static_assert(sizeof(test_pcm) == sizeof(*pcm));
	if (le32_to_cpu(pcm->pcm_id) != 3 || le32_to_cpu(pcm->dai_id) != 3)
		return -EINVAL;

	/* set_stream_info() in soc-topology.c. Recreate the legacy mask first. */
	p->channels_min = le32_to_cpu(caps->channels_min);
	p->channels_max = le32_to_cpu(caps->channels_max);
	p->rate_min = le32_to_cpu(caps->rate_min);
	p->rate_max = le32_to_cpu(caps->rate_max);
	p->formats = le64_to_cpu(caps->formats);
	if (snd_soc_runtime_calc_hw(&rtd, &hw, SNDRV_PCM_STREAM_PLAYBACK) ||
	    hw.rates || !hw.formats || !hw.channels_min)
		return -EINVAL;
	p->rates = le32_to_cpu(caps->rates);
	if (snd_soc_runtime_calc_hw(&rtd, &hw, SNDRV_PCM_STREAM_PLAYBACK) ||
	    hw.rates != SNDRV_PCM_RATE_48000 || hw.formats != SNDRV_PCM_FMTBIT_S16_LE ||
	    hw.rate_min != 48000 || hw.rate_max != 48000 ||
	    hw.channels_min != 2 || hw.channels_max != 2)
		return -EINVAL;
	pr_info("PHB110-ASOC-RATES old=0 new=%#x stereo=48000\n", hw.rates);
#ifdef CHECK_TX_GRAPH
	return check_tx_graph();
#else
	return 0;
#endif
}
module_init(test_rates);
MODULE_DESCRIPTION("Offline PHB110 PCM 3 rate mask regression for QEMU");
MODULE_LICENSE("GPL");
