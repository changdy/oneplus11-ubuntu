// SPDX-License-Identifier: GPL-2.0-only
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <poll.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#ifndef ABS_SND_PROFILE
#define ABS_SND_PROFILE 0x22
#endif

static long long monotonic_ms(void)
{
	struct timespec time;

	if (clock_gettime(CLOCK_MONOTONIC, &time)) {
		perror("clock_gettime");
		exit(EXIT_FAILURE);
	}
	return time.tv_sec * 1000LL + time.tv_nsec / 1000000;
}

static int record_position(int value, const char *kind, unsigned int *seen)
{
	if (value < 0 || value > 2) {
		fprintf(stderr, "Unexpected Hall slider position %d\n", value);
		return -1;
	}

	*seen |= 1U << value;
	printf("Hall %s ABS_SND_PROFILE=%d\n", kind, value);
	return 0;
}

static int read_position(int fd)
{
	struct input_absinfo position;

	if (ioctl(fd, EVIOCGABS(ABS_SND_PROFILE), &position) < 0) {
		perror("read Hall slider state");
		return -1;
	}
	return position.value;
}

int main(int argc, char **argv)
{
	const struct timespec settle = { .tv_nsec = 300000000 };
	struct input_event events[16];
	struct pollfd pollfd = { .events = POLLIN };
	unsigned int seen = 0;
	bool require_all = argc == 4 && !strcmp(argv[3], "--require-all");
	bool resync = false;
	long long deadline, remaining;
	char name[64] = "";
	char *end;
	long seconds;
	int last_position;
	int result = EXIT_FAILURE;

	if (argc != 3 && !require_all) {
		fprintf(stderr, "Usage: %s EVDEV SECONDS [--require-all]\n", argv[0]);
		return EXIT_FAILURE;
	}
	seconds = strtol(argv[2], &end, 10);
	if (*end || seconds < 1 || seconds > 60)
		return EXIT_FAILURE;

	setvbuf(stdout, NULL, _IOLBF, 0);
	pollfd.fd = open(argv[1], O_RDONLY | O_NONBLOCK | O_CLOEXEC);
	if (pollfd.fd < 0) {
		perror("open Hall slider");
		return EXIT_FAILURE;
	}

	if (ioctl(pollfd.fd, EVIOCGNAME(sizeof(name)), name) < 0 ||
	    strcmp(name, "Alert slider")) {
		fprintf(stderr, "Unexpected evdev device name\n");
		goto close_device;
	}

	nanosleep(&settle, NULL);
	last_position = read_position(pollfd.fd);
	if (last_position < 0 || record_position(last_position, "initial", &seen))
		goto close_device;

	deadline = monotonic_ms() + seconds * 1000;
	while ((remaining = deadline - monotonic_ms()) > 0) {
		ssize_t count;
		size_t index;
		int ready = poll(&pollfd, 1, remaining);

		if (ready < 0 && errno == EINTR)
			continue;
		if (ready < 0) {
			perror("poll Hall slider");
			goto close_device;
		}
		if (ready == 0)
			break;
		if (pollfd.revents & (POLLERR | POLLHUP | POLLNVAL))
			goto close_device;
		count = read(pollfd.fd, events, sizeof(events));
		if (count < 0 && (errno == EINTR || errno == EAGAIN))
			continue;
		if (count <= 0 || count % sizeof(events[0]))
			goto close_device;

		for (index = 0; index < (size_t)count / sizeof(events[0]); index++) {
			const struct input_event *event = &events[index];
			const char *kind = "event";
			int value;

			if (event->type == EV_SYN && event->code == SYN_DROPPED) {
				resync = true;
				continue;
			}
			if (resync) {
				if (event->type != EV_SYN || event->code != SYN_REPORT)
					continue;
				resync = false;
				kind = "resync";
				value = read_position(pollfd.fd);
				if (value < 0)
					goto close_device;
			} else if (event->type == EV_ABS && event->code == ABS_SND_PROFILE) {
				value = event->value;
			} else {
				continue;
			}
			if (value == last_position)
				continue;
			if (record_position(value, kind, &seen))
				goto close_device;
			last_position = value;
		}
	}
	printf("Hall observed position mask=0x%x\n", seen);
	if (require_all && seen != 0x7) {
		fprintf(stderr, "Hall test did not observe all three positions\n");
		goto close_device;
	}
	result = EXIT_SUCCESS;

close_device:
	close(pollfd.fd);
	return result;
}
