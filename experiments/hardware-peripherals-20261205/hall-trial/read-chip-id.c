#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <linux/i2c-dev.h>
#include <linux/i2c.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#ifndef HALL_OF_NODE
#define HALL_OF_NODE "/sys/firmware/devicetree/base/soc@0/geniqup@8c0000/i2c@884000"
#endif

static int read_id(int fd, unsigned int address, unsigned char *id)
{
	unsigned char reg = 0x09;
	struct i2c_msg messages[] = {
		{ .addr = address, .len = 1, .buf = &reg },
		{ .addr = address, .flags = I2C_M_RD, .len = 1, .buf = id },
	};
	struct i2c_rdwr_ioctl_data request = { .msgs = messages, .nmsgs = 2 };
	int ret = ioctl(fd, I2C_RDWR, &request);

	if (ret < 0 && (errno == ENXIO || errno == EREMOTEIO))
		return 0;
	if (ret != 2)
		return -1;
	return 1;
}

int main(int argc, char **argv)
{
	static const struct {
		unsigned int address;
		unsigned char id;
	} candidates[] = { { 0x18, 0x81 }, { 0x19, 0x81 }, { 0x0c, 0x9c }, { 0x0d, 0x9c } };
	char path[PATH_MAX], resolved[PATH_MAX], *end;
	unsigned int i, matched = 0;
	long bus;
	int fd;

	if (argc != 2)
		return 2;
	bus = strtol(argv[1], &end, 10);
	if (*end || end == argv[1] || bus < 0 || bus > 4095)
		return 2;
	snprintf(path, sizeof(path), "/sys/class/i2c-dev/i2c-%ld/device/of_node", bus);
	if (!realpath(path, resolved) || strcmp(resolved, HALL_OF_NODE)) {
		fprintf(stderr, "Adapter %ld is not the expected Hall bus\n", bus);
		return 3;
	}
	for (i = 0; i < sizeof(candidates) / sizeof(candidates[0]); i++) {
		snprintf(path, sizeof(path), "/sys/bus/i2c/devices/%ld-%04x/driver", bus, candidates[i].address);
		if (access(path, F_OK) == 0) {
			fprintf(stderr, "A kernel driver already owns Hall address 0x%02x\n", candidates[i].address);
			return 3;
		}
	}
	snprintf(path, sizeof(path), "/dev/i2c-%ld", bus);
	fd = open(path, O_RDWR | O_CLOEXEC);
	if (fd < 0) {
		perror(path);
		return 4;
	}
	for (i = 0; i < sizeof(candidates) / sizeof(candidates[0]); i++) {
		unsigned char id;
		int result = read_id(fd, candidates[i].address, &id);

		if (result < 0) {
			perror("read Hall identity");
			close(fd);
			return 5;
		}
		if (!result) {
			printf("Hall address 0x%02x: no response\n", candidates[i].address);
			continue;
		}
		printf("Hall address 0x%02x: ID 0x%02x\n", candidates[i].address, id);
		if (id == candidates[i].id)
			matched |= 1U << i;
	}
	close(fd);
	if (matched == 3 || matched == 12) {
		printf("Identified Hall pair: %s\n", matched == 3 ? "IST8801" : "MXM1120");
		return 0;
	}
	fprintf(stderr, "Expected exactly one complete Hall pair\n");
	return 6;
}
