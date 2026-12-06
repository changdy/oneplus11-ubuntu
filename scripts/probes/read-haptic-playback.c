// SPDX-License-Identifier: GPL-2.0-only
#define _POSIX_C_SOURCE 200809L
#include <fcntl.h>
#include <linux/input.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#define ENABLE_BIT 0x80
#define PLAY_DIRECT 0x81

struct playback_state {
	unsigned int enable;
	unsigned int play;
	unsigned int amplitude;
};

static int read_state(int fd, struct playback_state *state)
{
	char buffer[96];
	ssize_t length = pread(fd, buffer, sizeof(buffer) - 1, 0);

	if (length < 0) {
		perror("read PMIC haptics registers");
		return -1;
	}
	buffer[length] = '\0';
	if (sscanf(buffer, "enable=0x%x play=0x%x amplitude=0x%x",
		   &state->enable, &state->play, &state->amplitude) != 3 ||
	    state->enable > 0xff || state->play > 0xff || state->amplitude > 0xff) {
		fputs("Invalid PMIC haptics report\n", stderr);
		return -1;
	}
	return 0;
}

static void report(const char *phase, const struct playback_state *state)
{
	printf("Haptics %s enable=0x%02x play=0x%02x amplitude=0x%02x\n",
	       phase, state->enable, state->play, state->amplitude);
}

static int wait_state(int fd, struct playback_state *state, int playing)
{
	const struct timespec interval = { .tv_nsec = 5000000 };

	for (int attempt = 0; attempt < 60; attempt++) {
		if (read_state(fd, state))
			return -1;
		if (playing) {
			if ((state->enable & ENABLE_BIT) && state->play == PLAY_DIRECT &&
			    state->amplitude > 0)
				return 0;
		} else if (!(state->play & ENABLE_BIT)) {
			return 0;
		}
		nanosleep(&interval, NULL);
	}
	return -1;
}

int main(int argc, char **argv)
{
	struct ff_effect pulse = {
		.type = FF_RUMBLE,
		.id = -1,
		.replay = { .length = 120 },
		.u.rumble = { .strong_magnitude = 0x3000 },
	};
	struct input_event event = { .type = EV_FF, .value = 1 };
	struct playback_state state;
	char name[64] = "";
	int result = EXIT_FAILURE;
	int input, registers;

	if (argc != 3) {
		fputs("Usage: read-haptic-playback EVDEV PLAYBACK_STATE\n", stderr);
		return 2;
	}
	input = open(argv[1], O_RDWR | O_CLOEXEC);
	if (input < 0) {
		perror("open haptics input");
		return result;
	}
	if (ioctl(input, EVIOCGNAME(sizeof(name)), name) < 0 ||
	    strcmp(name, "qcom-spmi-haptics")) {
		fputs("Unexpected haptics input device\n", stderr);
		goto close_input;
	}
	registers = open(argv[2], O_RDONLY | O_CLOEXEC);
	if (registers < 0) {
		perror("open PMIC haptics readback");
		goto close_input;
	}
	if (read_state(registers, &state))
		goto close_registers;
	report("before", &state);
	if (state.play & ENABLE_BIT) {
		fputs("Haptics were already playing\n", stderr);
		goto close_registers;
	}
	if (ioctl(input, EVIOCSFF, &pulse) < 0) {
		perror("upload haptics pulse");
		goto close_registers;
	}

	event.code = pulse.id;
	if (write(input, &event, sizeof(event)) != sizeof(event))
		perror("start haptics pulse");
	else if (wait_state(registers, &state, 1))
		fputs("Haptics request produced no active register readback\n", stderr);
	else {
		report("during", &state);
		if (wait_state(registers, &state, 0))
			fputs("Haptics playback register did not clear at expiry\n", stderr);
		else {
			report("after auto-stop", &state);
			result = EXIT_SUCCESS;
		}
	}

	if (result != EXIT_SUCCESS) {
		event.value = 0;
		if (write(input, &event, sizeof(event)) != sizeof(event))
			perror("stop haptics pulse");
	}
	if (ioctl(input, EVIOCRMFF, pulse.id) < 0) {
		perror("erase haptics pulse");
		result = EXIT_FAILURE;
	}
close_registers:
	close(registers);
close_input:
	close(input);
	return result;
}
