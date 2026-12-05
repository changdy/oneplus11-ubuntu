#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <sys/socket.h>

/* Linux Bluetooth socket UAPI. Use the controller index, without BlueZ D-Bus. */
#define BTPROTO_HCI 1
#define HCIDEVUP _IOW('H', 201, int)

int main(int argc, char **argv)
{
    if (argc != 2 || argv[1][0] < '0' || argv[1][0] > '9')
        return 2;

    char *end;
    unsigned long index = strtoul(argv[1], &end, 10);
    if (*end || index > USHRT_MAX)
        return 2;

    int socket_fd = socket(AF_BLUETOOTH, SOCK_RAW, BTPROTO_HCI);
    if (socket_fd < 0) {
        perror("Bluetooth HCI socket");
        return 1;
    }
    if (ioctl(socket_fd, HCIDEVUP, (int)index) < 0 && errno != EALREADY) {
        perror("Bluetooth controller power-on");
        return 1;
    }
    return 0;
}
