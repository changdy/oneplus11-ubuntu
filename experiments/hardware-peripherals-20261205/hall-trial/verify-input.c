#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#ifndef ABS_SND_PROFILE
#define ABS_SND_PROFILE 0x22
#endif

static int absolute_position(int fd)
{
	struct input_absinfo info;

	if (ioctl(fd, EVIOCGABS(ABS_SND_PROFILE), &info) < 0)
		return -1;
	return info.value;
}

static int select_position(const char *parameter, int value)
{
	char data[2] = { '0' + value, '\n' };
	int fd = open(parameter, O_WRONLY | O_CLOEXEC);
	ssize_t written;

	if (fd < 0)
		return -1;
	written = write(fd, data, sizeof(data));
	close(fd);
	return written == sizeof(data) ? 0 : -1;
}

int main(int argc, char **argv)
{
	static const int sequence[] = { 2, 0, 1, 0, 2, 1 };
	struct input_event events[16];
	struct pollfd device = { .events = POLLIN };
	unsigned int step;

	if (argc != 3)
		return 2;
	device.fd = open(argv[1], O_RDONLY | O_CLOEXEC | O_NONBLOCK);
	if (device.fd < 0)
		return 3;
	if (!strcmp(argv[2], "wait-remove")) {
		puts("open input reader ready");
		fflush(stdout);
		for (step = 0; step < 12; step++) {
			if (poll(&device, 1, 500) <= 0)
				continue;
			if (read(device.fd, events, sizeof(events)) < 0 && errno == ENODEV) {
				puts("open reader observed device removal");
				return 0;
			}
		}
		return 4;
	}
	if (absolute_position(device.fd) != 1)
		return 5;
	for (step = 0; step < sizeof(sequence) / sizeof(sequence[0]); step++) {
		int expected = sequence[step];
		int attempt;

		if (select_position(argv[2], expected))
			return 6;
		for (attempt = 0; attempt < 5; attempt++) {
			ssize_t got;
			unsigned int n;

			if (poll(&device, 1, 300) <= 0)
				continue;
			got = read(device.fd, events, sizeof(events));
			if (got < 0)
				continue;
			for (n = 0; n < got / sizeof(events[0]); n++) {
				if (events[n].type == EV_ABS && events[n].code == ABS_SND_PROFILE &&
				    events[n].value == expected)
					goto observed;
			}
		}
		fprintf(stderr, "missing event for profile %d\n", expected);
		return 7;
observed:
		if (absolute_position(device.fd) != expected)
			return 8;
		printf("ABS_SND_PROFILE event and readback = %d\n", expected);
	}
	return 0;
}
