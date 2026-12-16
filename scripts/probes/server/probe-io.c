// SPDX-License-Identifier: GPL-2.0-only
// The probe creates zram1 itself. Never accept a pathname from the caller.
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <time.h>
#include <unistd.h>

static double now(void)
{
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts))
        exit(2);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}

int main(void)
{
    enum { block = 65536, count = 64 };
    unsigned int maj, min;
    struct stat meta;
    void *buffer;
    unsigned char pattern[block];
    FILE *identity = fopen("/sys/block/zram1/dev", "r");

    if (!identity || fscanf(identity, "%u:%u", &maj, &min) != 2 ||
        access("/sys/module/salami_trial_reset", F_OK) ||
        access("/probe/tests.sh", F_OK) ||
        posix_memalign(&buffer, block, block))
        return 1;
    fclose(identity);
    int fd = open("/dev/zram1", O_RDWR | O_NOFOLLOW | O_DIRECT | O_EXCL);
    if (fd < 0 || fstat(fd, &meta) || !S_ISBLK(meta.st_mode) ||
        meta.st_rdev != makedev(maj, min))
        return 2;
    for (int j = 0; j < block; j++)
        pattern[j] = (unsigned char)j;
    double start = now();
    for (int i = 0; i < count; i++) {
        pattern[0] = i;
        memcpy(buffer, pattern, block);
        if (pwrite(fd, buffer, block, (off_t)i * block) != block)
            return 3;
    }
    if (fsync(fd))
        return 4;
    double written = now();
    for (int i = 0; i < count; i++) {
        pattern[0] = i;
        if (pread(fd, buffer, block, (off_t)i * block) != block ||
            memcmp(pattern, buffer, block))
            return 5;
    }
    double end = now();
    close(fd);
    free(buffer);
    printf("IO 4194304 bytes at 1048576 Bps write=%.3f read=%.3f compare=OK\n",
           written - start, end - written);
    return written - start >= 3 && end - written >= 3 ? 0 : 6;
}
