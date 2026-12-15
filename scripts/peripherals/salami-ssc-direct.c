// SPDX-License-Identifier: GPL-2.0-or-later
/* FastRPC generic channel for a single PHB110 light source. */
#include <inttypes.h>
#include <linux/dma-buf.h>
#include <math.h>
#include <misc/fastrpc.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#include <libhexagonrpc/error.h>
#include <libhexagonrpc/handle.h>
#include "listener.h"

enum { RING = 65536, SUID_REQ = 512, SUID_EVENT = 768, ON_CHANGE = 514, SENSOR_EVENT = 1025 };
enum { REGISTRY, FRONT, REAR, IRQ, TIMER, RESAMPLER, ACCEL, FOLD, REMOTE, DAE, NAME_COUNT };
static const char *const names[NAME_COUNT] = {
    [REGISTRY]="registry", [FRONT]="ambient_light", [REAR]="ambient_light_rear",
    [IRQ]="interrupt", [TIMER]="timer", [RESAMPLER]="resampler", [ACCEL]="accel",
    [FOLD]="fold_state", [REMOTE]="remote_proc_state", [DAE]="data_acquisition_engine"
};
static const uint8_t lookup[16] = { [0 ... 15] = 0xab };
static atomic_int ring_fd = -1;
static uint64_t local_addr, remote_addr;
static uint32_t handle;
static int rpc_fd;
static volatile sig_atomic_t stopping;

static int is_light(int key)
{
    return key == FRONT || key == REAR;
}

static void stop_sampling(int sig)
{
    stopping = 1;
}

/* Only answer callbacks for the buffer mapped by this process. */
uint32_t als_share(void *ctx, const struct fastrpc_io_buffer *in, struct fastrpc_io_buffer *out)
{
    uint32_t fields[2];
    int fd = atomic_load(&ring_fd);
    if (fd < 0 || in->s != sizeof(fields) || out->s != 16)
        return AEE_EBADPARM;
    memcpy(fields, in->p, sizeof(fields));
    if (fields[0] != (uint32_t)fd || fields[1] != RING || !local_addr || !remote_addr)
        return AEE_EBADPARM;
    uint64_t pair[] = { local_addr, remote_addr };
    memcpy(out->p, pair, sizeof(pair));
    return 0;
}

uint32_t als_release(void *ctx, const struct fastrpc_io_buffer *in, struct fastrpc_io_buffer *out)
{
    uint64_t addr;
    uint32_t size;
    if (atomic_load(&ring_fd) < 0 || (in->s != 12 && in->s != 16))
        return AEE_EBADPARM;
    memcpy(&addr, in->p, 8);
    memcpy(&size, (uint8_t *)in->p + 8, 4);
    /* The worker owns the allocation until the channel is deleted. */
    return addr == remote_addr && size == RING ? 0 : AEE_EBADPARM;
}

static const struct hrpc_arg_def_interp4 share_args[] = {
    { HRPC_ARG_WORD, 4 }, { HRPC_ARG_WORD, 4 }, { HRPC_ARG_OUT_BLOB, 8 }, { HRPC_ARG_OUT_BLOB, 8 }
};
static const struct hrpc_arg_def_interp4 release_args[] = {
    { HRPC_ARG_WORD, 8 }, { HRPC_ARG_WORD, 4 }
};
const struct hrpc_method_def_interp4 als_share_def = { .msg_id=4, .n_args=4, .args=share_args };
const struct hrpc_method_def_interp4 als_release_def = { .msg_id=5, .n_args=2, .args=release_args };

#define BUFFER(p,n) { .ptr=(uintptr_t)(p), .length=(n), .fd=-1 }

static int invoke(uint32_t method, unsigned inputs, unsigned outputs, struct fastrpc_invoke_args *a)
{
    struct fastrpc_invoke call = {
        .handle=handle, .sc=(method << 24) | (inputs << 16) | (outputs << 8), .args=(uintptr_t)a
    };
    int rc = ioctl(rpc_fd, FASTRPC_IOCTL_INVOKE, &call);
    if (rc)
        fprintf(stderr, "SSC direct method %u failed (%d)\n", method, rc);
    return rc;
}

static int configure(uint32_t channel, const uint8_t *payload, uint32_t length)
{
    uint32_t header[] = { channel, length };
    struct fastrpc_invoke_args args[] = { BUFFER(header, sizeof(header)), BUFFER(payload, length) };
    return invoke(3, 2, 0, args);
}

/* sns_direct_channel_config_msg.set_client_req, uncalibrated and unresampled.
 * All variable lengths here are below 128, so each uses one protobuf byte. */
static int request(uint32_t channel, const uint8_t suid[16], uint32_t msg, const char *name)
{
    size_t n = name ? strlen(name) : 0;
    if (n > 32)
        return -1;
    uint8_t buf[80] = { 0xa2, 6, 0, 13, 0, 0, 0, 0, 18, 24, 10, 18, 9, [21]=17,
                        [30]=16, 0, 24, 0, 26, 0, 18, 0, 10, 0 };
    size_t len = name ? n + 44 : 38;
    buf[2] = len - 3;
    memcpy(buf + 4, &msg, 4);
    memcpy(buf + 13, suid, 8);
    memcpy(buf + 22, suid + 8, 8);
    buf[35] = len - 36;
    buf[37] = len - 38;
    if (name) {
        buf[39] = n;
        memcpy(buf + 40, name, n);
        memcpy(buf + 40 + n, (uint8_t[]){ 16, 1, 24, 0 }, 4);
    }
    return configure(channel, buf, len);
}

/* Distinguish an empty list from a missing or malformed response. */
static int decode_id(const uint8_t *p, size_t n, uint8_t id[16], int *present)
{
    *present = 0;
    if (n < 2 || p[0] != 10 || p[1] > n - 2)
        return -1;
    size_t len = p[1], end = len + 2;
    if (len && !p[end - 1])
        len--;
    for (int i = 0; i < NAME_COUNT; ++i) {
        if (len != strlen(names[i]) || memcmp(p + 2, names[i], len))
            continue;
        if (end == n || !p[end])
            return i;
        if (n - end < 20 || p[end] != 18 || p[end + 1] != 18 ||
            p[end + 2] != 9 || p[end + 11] != 17)
            return -1;
        memcpy(id, p + end + 3, 8);
        memcpy(id + 8, p + end + 12, 8);
        if (!memcmp(id, (uint8_t[16]){0}, 16) || !memcmp(id, lookup, 16))
            return -1;
        *present = 1;
        return i;
    }
    return -1;
}

/* sns_std_sensor_event. A light sample's first float is lux. */
static int decode_light(const uint8_t *p, size_t n, float *lux)
{
    int have_data = 0, status = 0;
    while (n && *p) {
        uint8_t tag = *p++;
        --n;
        if (!n)
            return 0;
        if (tag == 16) {
            status = *p++;
            --n;
        } else if (tag == 13 || tag == 10) {
            size_t bytes = 4;
            if (tag == 10) {
                bytes = *p++;
                --n;
            }
            if (!bytes || bytes % 4 || bytes > n)
                return 0;
            if (!have_data)
                memcpy(lux, p, 4);
            have_data = 1;
            p += bytes;
            n -= bytes;
        } else {
            return 0;
        }
    }
    return have_data && status >= 1 && status <= 3 && isfinite(*lux) && *lux >= 0;
}

/* The generic channel publishes a 16-byte header followed by a padded payload.
 * Bound this diagnostic to one pass over the ring, without wrapping old data. */
static int watch(unsigned char *ring, int dma, int source, unsigned seconds, uint8_t id[16])
{
    size_t pos = 0;
    uint64_t last = 0;
    int reported[NAME_COUNT] = {0};
    for (unsigned i = 0; i < seconds * 20 && !stopping; ++i) {
        usleep(50000);
        struct dma_buf_sync sync = { .flags=DMA_BUF_SYNC_START | DMA_BUF_SYNC_READ };
        if (ioctl(dma, DMA_BUF_IOCTL_SYNC, &sync))
            return -1;
        int selected = -1;
        while (pos <= RING - 16) {
            uint64_t ts;
            uint32_t event, len;
            memcpy(&ts, ring + pos, 8);
            memcpy(&event, ring + pos + 8, 4);
            memcpy(&len, ring + pos + 12, 4);
            if (!ts || !len)
                break;
            if (len > RING - pos - 16 || len % 16) {
                pos = RING;
                break;
            }
            const uint8_t *p = ring + pos + 16;
            pos += 16 + len;
            if (source < 0 && event == SUID_EVENT) {
                int present;
                int key = decode_id(p, len, id, &present);
                if (key < 0)
                    continue;
                if (reported[key] != present + 1) {
                    fprintf(stderr, "SSC direct %s SUID list %s\n",
                            names[key], present ? "nonempty" : "empty");
                    reported[key] = present + 1;
                }
                if (present && is_light(key)) {
                    selected = key;
                    break;
                }
            } else if (source >= 0 && event == SENSOR_EVENT && ts > last) {
                float lux;
                if (decode_light(p, len, &lux)) {
                    printf("SSC light event %" PRIu64 " ns %.9f Lux\n", ts, lux);
                    last = ts;
                }
            }
        }
        sync.flags = DMA_BUF_SYNC_END | DMA_BUF_SYNC_READ;
        if (ioctl(dma, DMA_BUF_IOCTL_SYNC, &sync) || pos > RING - 16)
            return -1;
        if (selected >= 0)
            return selected;
    }
    return source;
}

static int channel(unsigned char *ring, int dma, uint8_t id[16], int source, unsigned seconds)
{
    uint32_t size = RING, ch = 0;
    uint8_t create[] = { 10, 10, 13, 0, 0, 0, 0, 21, 0, 0, 0, 0, 16, 1 };
    uint32_t len = sizeof(create);
    memcpy(create + 3, &dma, 4);
    memcpy(create + 8, &size, 4);
    struct fastrpc_invoke_args args[] = { BUFFER(&len, 4), BUFFER(create, len), BUFFER(&ch, 4) };
    memset(ring, 0, RING);
    if (invoke(2, 2, 1, args))
        return -1;
    int result = -1;
    struct timespec now;
    uint64_t ticks, hz;
    if (clock_gettime(CLOCK_BOOTTIME, &now))
        goto done;
    asm volatile("isb; mrs %0, cntvct_el0" : "=r"(ticks));
    asm volatile("mrs %0, cntfrq_el0" : "=r"(hz));
    if (hz != 19200000)
        goto done;
    uint64_t offset = ((uint64_t)now.tv_sec - ticks / hz) * 1000000000 + now.tv_nsec
                    - (ticks % hz * 1000000000 + hz / 2) / hz;
    uint8_t sync[12] = { 0xb2, 6, 9, 9 };
    memcpy(sync + 4, &offset, 8);
    if (configure(ch, sync, sizeof(sync)))
        goto done;
    if (source < 0) {
        /* Only FRONT and REAR can be selected by watch(). A failed diagnostic
         * lookup must not suppress a working light source. */
        int requested = 0;
        for (int i = 0; i < NAME_COUNT; ++i) {
            if (request(ch, lookup, SUID_REQ, names[i]))
                fprintf(stderr, "SSC direct %s lookup failed\n", names[i]);
            else if (is_light(i))
                requested = 1;
        }
        if (!requested)
            goto done;
    } else if (request(ch, id, ON_CHANGE, NULL)) {
        goto done;
    }
    result = watch(ring, dma, source, seconds, id);
done:
    {
        struct fastrpc_invoke_args del = BUFFER(&ch, 4);
        return invoke(4, 1, 0, &del) ? -1 : result;
    }
}

static int sample(unsigned seconds)
{
    struct fastrpc_alloc_dma_buf dma = { .size=RING };
    int rc = 2;
    if (ioctl(rpc_fd, FASTRPC_IOCTL_ALLOC_DMA_BUFF, &dma))
        return rc;
    unsigned char *ring = mmap(NULL, RING, PROT_READ | PROT_WRITE, MAP_SHARED, dma.fd, 0);
    if (ring == MAP_FAILED)
        goto close_dma;
    struct fastrpc_mem_map m = {
        .fd=dma.fd, .flags=FASTRPC_MAP_STATIC, .length=RING, .vaddrin=(uintptr_t)ring
    };
    if (ioctl(rpc_fd, FASTRPC_IOCTL_MEM_MAP, &m))
        goto unmap;
    local_addr = (uintptr_t)ring;
    remote_addr = m.vaddrout;
    atomic_store(&ring_fd, dma.fd);
    uint8_t id[16];
    unsigned discovery = seconds < 15 ? 15 : seconds > 120 ? 120 : seconds;
    fprintf(stderr, "SSC direct discovery window %u s\n", discovery);
    int source = channel(ring, dma.fd, id, -1, discovery);
    if (source >= 0 && !stopping) {
        fprintf(stderr, "SSC direct source %s\n", names[source]);
        if (channel(ring, dma.fd, id, source, seconds) == source)
            rc = 0;
    } else {
        fprintf(stderr, "SSC direct could not resolve front or rear light SUID\n");
    }
    atomic_store(&ring_fd, -1);
    struct fastrpc_mem_unmap u = { .fd=dma.fd, .length=RING, .vaddr=m.vaddrout };
    if (ioctl(rpc_fd, FASTRPC_IOCTL_MEM_UNMAP, &u))
        rc = 2;
unmap:
    munmap(ring, RING);
close_dma:
    close(dma.fd);
    return rc;
}

void *als_worker(void *unused)
{
    const char *duration = getenv("SALAMI_LIGHT_SECONDS");
    const char *fd = getenv("HEXAGONRPC_FD");
    const char *uri = "file:///libsns_direct_channel_skel.so?"
                      "sns_direct_channel_skel_handle_invoke&_modver=1.0&_dom=adsp";
    char error[256] = {0};
    if (!duration || !fd)
        exit(2);
    int seconds = atoi(duration);
    rpc_fd = atoi(fd);
    if (seconds < 2 || seconds > 3600 || rpc_fd < 3)
        exit(2);
    signal(SIGTERM, stop_sampling);
    signal(SIGINT, stop_sampling);
    /* Allow the reverse listener to finish initial registry service. */
    sleep(6);
    if (stopping)
        exit(2);
    if (hexagonrpc_open(rpc_fd, uri, &handle, sizeof(error), error)) {
        fprintf(stderr, "SSC direct open failed %.240s\n", error);
        exit(2);
    }
    int rc = sample(seconds);
    hexagonrpc_close(rpc_fd, handle);
    exit(rc);
}
