// SPDX-License-Identifier: GPL-2.0-only
/* Loaded by /init only in an opt-in, read-only RAM trial. */
#include <linux/hrtimer.h>
#include <linux/module.h>
#include <linux/reboot.h>

static struct hrtimer reset_timer;

static enum hrtimer_restart reset_trial(struct hrtimer *timer)
{
	pr_emerg("salami-trial-reset: eight-minute deadline reached, requesting emergency restart\n");
	emergency_restart();
	return HRTIMER_NORESTART;
}

static int __init arm_trial_reset(void)
{
	/* An absolute deadline includes time spent reaching the initramfs. */
	hrtimer_setup(&reset_timer, reset_trial, CLOCK_BOOTTIME, HRTIMER_MODE_ABS_HARD);
	hrtimer_start(&reset_timer, ktime_set(8 * 60, 0), HRTIMER_MODE_ABS_HARD);
	pr_info("salami-trial-reset: armed for 480 seconds since kernel boot\n");
	return 0;
}
module_init(arm_trial_reset);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("One-boot emergency restart deadline for a Salami RAM trial");
