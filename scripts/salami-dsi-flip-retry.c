// SPDX-License-Identifier: MIT
// Retry transient KMS back-pressure on the Salami phone's internal panel.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stdbool.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <time.h>
#include <unistd.h>

/* DRM_MODE_PAGE_FLIP_EVENT | DRM_MODE_ATOMIC_NONBLOCK. */
static const uint32_t nonblocking_page_flip = 0x0201;
static const int64_t retry_budget_ns = 18000000;
static const int64_t retry_interval_ns = 2000000;
static atomic_bool reported_recovery;
struct _drmModeAtomicReq;

static bool is_internal_display(int fd)
{
    struct stat device;
    if (fstat(fd, &device) < 0 || !S_ISCHR(device.st_mode))
        return false;

    char link[64];
    char target[256];
    snprintf(link, sizeof(link), "/sys/dev/char/%u:%u/device",
             major(device.st_rdev), minor(device.st_rdev));
    ssize_t size = readlink(link, target, sizeof(target) - 1);
    if (size < 0 || (size_t)size == sizeof(target) - 1)
        return false;

    target[size] = '\0';
    const char *name = strrchr(target, '/');
    return name && strcmp(name + 1, "ae01000.display-controller") == 0;
}

static int64_t monotonic_ns(void)
{
    struct timespec time;
    if (clock_gettime(CLOCK_MONOTONIC, &time) != 0)
        return -1;

    return (int64_t)time.tv_sec * 1000000000 + time.tv_nsec;
}

int drmModeAtomicCommit(int fd, struct _drmModeAtomicReq *request, uint32_t flags, void *data)
{
    int (*commit)(int, struct _drmModeAtomicReq *, uint32_t, void *) =
        dlsym(RTLD_NEXT, "drmModeAtomicCommit");
    if (!commit) {
        errno = ENOSYS;
        return -ENOSYS;
    }

    int result = commit(fd, request, flags, data);
    int error = errno;
    if (result != -EBUSY || flags != nonblocking_page_flip ||
        strcmp(program_invocation_short_name, "phoc") != 0 ||
        !is_internal_display(fd)) {
        errno = error;
        return result;
    }

    /* KMS has not accepted this request while the previous flip is pending.
     * Keep its flags and buffer lifetimes intact while waiting for completion.
     */
    int64_t now = monotonic_ns();
    int64_t deadline = now + retry_budget_ns;
    while (now >= 0 && now + retry_interval_ns < deadline) {
        int64_t next = now + retry_interval_ns;
        struct timespec wake = { next / 1000000000, next % 1000000000 };
        if (clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &wake, NULL) != 0)
            break;

        now = monotonic_ns();
        if (now < 0 || now >= deadline)
            break;

        result = commit(fd, request, flags, data);
        error = errno;
        if (result == 0 && !atomic_exchange(&reported_recovery, true)) {
            static const char message[] = "salami-dsi: pending page flip completed, retry submitted\n";
            (void)fputs(message, stderr);
        }
        if (result != -EBUSY)
            break;
        now = monotonic_ns();
    }

    errno = error;
    return result;
}
