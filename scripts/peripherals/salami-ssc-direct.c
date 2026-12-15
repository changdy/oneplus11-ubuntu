// SPDX-License-Identifier: GPL-2.0-or-later
/* FastRPC generic channel. Only one physical source per channel. */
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

/* A transient unit may sit in the boot queue after the shell's last check. */
static int within_window(const char *early, int clock_rc, time_t secs)
{
    return !early || (!strcmp(early, "1") && !clock_rc && secs >= 0 && secs < 28);
}

int als_may_attach(void)
{
    const char *early = getenv("SALAMI_SSC_EARLY");
    if (!early)
        return 1;
    struct timespec now = {0};
    int rc = clock_gettime(CLOCK_BOOTTIME, &now);
    if (!within_window(early, rc, now.tv_sec)) {
        fprintf(stderr, "SSC direct refusing late or invalid attachment at %jd s\n",
                (intmax_t)now.tv_sec);
        return 0;
    }
    return 1;
}

enum { RING = 65536, SUID_REQ = 512, REG_READ = 512, REG_EVENT = 514, STREAM = 513, ON_CHANGE = 514,
       SUID_EVENT = 768, PROX_EVENT = 769, SENSOR_EVENT = 1025 };
enum { REGISTRY, FRONT, REAR, ACCEL, GYRO, MAG, PROX, IRQ, TIMER, ASYNC_PORT, DAE,
       RESAMPLER, FOLD, REMOTE, DIAG, THRESHOLD, TEMP, PRESSURE, NAME_COUNT };
static const char *const names[NAME_COUNT] = {
    [REGISTRY]="registry", [FRONT]="ambient_light", [REAR]="ambient_light_rear",
    [ACCEL]="accel", [GYRO]="gyro", [MAG]="mag", [PROX]="proximity",
    [IRQ]="interrupt", [TIMER]="timer", [ASYNC_PORT]="async_com_port",
    [DAE]="data_acquisition_engine", [RESAMPLER]="resampler", [FOLD]="fold_state",
    [REMOTE]="remote_proc_state", [DIAG]="diag_sensor", [THRESHOLD]="threshold",
    [TEMP]="sensor_temperature", [PRESSURE]="pressure"
};
static const uint8_t lookup[16] = { [0 ... 15] = 0xab };
/* Platform alternatives are not evidence of a particular populated chip.
 * Never emit group data (which can include device-specific parameters). */
static const char *const groups[] = {
    "sns_irq", "dae", "sns_cm", "sns_dynamic_libraries",
    "default_sensors.ambient_light", "default_sensors.proximity",
    "default_sensors.accel", "default_sensors.gyro", "default_sensors.mag",
    "alsps_platform.config", "cct_rear_platform.config", "tmd2755_0_platform.config",
    "bmi26x_0_platform.config", "icm4x6xx_0_platform.config",
    "lsm6dsv_0_platform.config", "lsm6dsv_1_platform.config",
    "ak0991x_0_platform.config", "mmc56x3x_0_platform.config"
};
enum { GROUP_COUNT = sizeof(groups) / sizeof(*groups) };
static atomic_int ring_fd = -1;
static uint64_t local_addr, remote_addr;
static uint32_t handle;
static int rpc_fd;
static volatile sig_atomic_t stopping;

static int is_light(int key)
{
    return key == FRONT || key == REAR;
}

static int is_vector(int key)
{
    return key == ACCEL || key == GYRO || key == MAG;
}

struct inventory {
    uint8_t ids[NAME_COUNT][16];
    int present[NAME_COUNT];
};

/* Desktop startup needs discovery only. Never select the rear sensor as a
 * substitute for the light falling on the screen. */
static int display_ready(const struct inventory *sensors)
{
    return sensors->present[FRONT] && sensors->present[ACCEL] &&
           memcmp(sensors->ids[FRONT], sensors->ids[ACCEL], 16) &&
           (!sensors->present[REGISTRY] ||
            (memcmp(sensors->ids[FRONT], sensors->ids[REGISTRY], 16) &&
             memcmp(sensors->ids[ACCEL], sensors->ids[REGISTRY], 16)));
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
static int request(uint32_t channel, const uint8_t suid[16], int source, const char *name)
{
    /* Message 513 is a write on registry. Select the protocol by source,
     * never by the payload size or the numeric request ID alone. */
    uint32_t msg;
    if (source == REGISTRY && name)
        msg = REG_READ;
    else if (source == -1 && name)
        msg = SUID_REQ;
    else if (!name && is_vector(source))
        msg = STREAM;
    else if (!name && (is_light(source) || source == PROX))
        msg = ON_CHANGE;
    else
        return -1;
    size_t n = name ? strlen(name) : 0;
    if (n > 32)
        return -1;
    uint8_t buf[80] = { 0xa2, 6, 0, 13, 0, 0, 0, 0, 18, 24, 10, 18, 9, [21]=17,
                        [30]=16, 0, 24, 0, 26, 0, 18, 0, 10, 0 };
    size_t len = source == REGISTRY ? n + 41 : name ? n + 44 : msg == STREAM ? 43 : 38;
    buf[2] = len - 3;
    memcpy(buf + 4, &msg, 4);
    memcpy(buf + 13, suid, 8);
    memcpy(buf + 22, suid + 8, 8);
    buf[35] = len - 36;
    buf[37] = len - 38;
    if (source == REGISTRY) {
        buf[39] = n + 1;
        memcpy(buf + 40, name, n + 1);
    } else if (name) {
        buf[39] = n;
        memcpy(buf + 40, name, n);
        memcpy(buf + 40 + n, (uint8_t[]){ 16, 1, 24, 0 }, 4);
    } else if (msg == STREAM) {
        /* sns_std_sensor_config.sample_rate, fixed32 field 1. */
        float rate = 10.0f;
        buf[38] = 13;
        memcpy(buf + 39, &rate, sizeof(rate));
    }
    return configure(channel, buf, len);
}

/* sns_registry_read_event { name, data }. Only decode the outer envelope.
 * As the entire ring is 64 KiB, lengths occupy at most three bytes. */
static int registry_group(const uint8_t *p, size_t n, size_t *bytes)
{
    if (n < 5 || p[0] != 10 || !p[1] || p[1] > 33 || p[1] > n - 4)
        return -1;
    size_t len = p[1], pos = 2 + len;
    if (!p[pos - 1])
        --len;
    if (p[pos++] != 18)
        return -1;
    size_t size = 0;
    for (unsigned shift = 0; ; shift += 7) {
        if (shift > 14 || pos >= n)
            return -1;
        unsigned byte = p[pos++];
        size |= (byte & 127u) << shift;
        if (!(byte & 128))
            break;
    }
    if (size > n - pos)
        return -1;
    for (int i = 0; i < GROUP_COUNT; ++i) {
        if (strlen(groups[i]) == len && !memcmp(p + 2, groups[i], len)) {
            *bytes = size;
            return i;
        }
    }
    return -1;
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

/* sns_std_sensor_event. Accept packed and unpacked floats. Never use a
 * partial vector or substitute its magnitude for a light measurement. */
static int decode_sample(const uint8_t *p, size_t n, float *out, size_t required)
{
    size_t count = 0;
    int status = 0;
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
            for (size_t i = 0; i < bytes && count < required; i += 4) {
                memcpy(out + count, p + i, 4);
                if (!isfinite(out[count++]))
                    return 0;
            }
            p += bytes;
            n -= bytes;
        } else {
            return 0;
        }
    }
    return count == required && status >= 1 && status <= 3 ? status : 0;
}

static int decode_light(const uint8_t *p, size_t n, float *lux)
{
    return decode_sample(p, n, lux, 1) && *lux >= 0;
}

/* PHB110 .831 libsnsapi: event 769, state, raw count and sample status.
 * The count is not a distance in centimetres. */
static int decode_proximity(const uint8_t *p, size_t n, unsigned *near)
{
    unsigned seen = 0, value[4] = {0};
    while (n && *p) {
        unsigned tag = *p++;
        --n;
        if (tag != 8 && tag != 16 && tag != 24)
            return 0;
        unsigned key = tag >> 3;
        if (seen & (1u << key))
            return 0;
        seen |= 1u << key;
        for (unsigned shift = 0; ; shift += 7) {
            if (!n || (shift == 28 && *p > 15))
                return 0;
            unsigned byte = *p++;
            --n;
            value[key] |= (byte & 127) << shift;
            if (!(byte & 128))
                break;
        }
    }
    if (seen != 14 || value[1] > 1 || value[3] < 1 || value[3] > 3)
        return 0;
    *near = value[1];
    return value[3];
}

static int report_sample(int source, uint32_t event, uint64_t ts,
                         const uint8_t *p, size_t len, int survey)
{
    float v[3];
    int status;
    if (is_light(source) && event == SENSOR_EVENT && decode_light(p, len, v)) {
        if (survey)
            printf("SSC reading %s %" PRIu64 " %.9f lux\n", names[source], ts, v[0]);
        else
            printf("SSC light event %" PRIu64 " ns %.9f Lux\n", ts, v[0]);
        return 1;
    }
    if (!survey)
        return 0;
    if (is_vector(source) && event == SENSOR_EVENT && (status = decode_sample(p, len, v, 3))) {
        printf("SSC reading %s %" PRIu64 " %.9g %.9g %.9g status=%d\n",
               names[source], ts, v[0], v[1], v[2], status);
        return 1;
    }
    unsigned near;
    if (source == PROX && event == PROX_EVENT && (status = decode_proximity(p, len, &near))) {
        printf("SSC reading proximity %" PRIu64 " %s status=%d\n",
               ts, near ? "near" : "far", status);
        return 1;
    }
    return 0;
}

/* The generic channel publishes a 16-byte header followed by a padded payload.
 * Bound this diagnostic to one pass over the ring, without wrapping old data. */
static int watch(unsigned char *ring, int dma, int source, unsigned seconds, uint8_t id[16],
                 struct inventory *survey)
{
    size_t pos = 0;
    uint64_t last = 0;
    int reported[NAME_COUNT] = {0};
    int seen[GROUP_COUNT] = {0};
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
                if (survey) {
                    survey->present[key] = present;
                    if (present)
                        memcpy(survey->ids[key], id, 16);
                } else if (present && is_light(key)) {
                    selected = key;
                    break;
                }
            } else if (source == REGISTRY && event == REG_EVENT) {
                size_t bytes;
                int group = registry_group(p, len, &bytes);
                if (group >= 0 && !seen[group]) {
                    fprintf(stderr, "SSC direct registry %s data_bytes=%zu\n", groups[group], bytes);
                    seen[group] = 1;
                }
            } else if (source >= 0 && ts > last &&
                       report_sample(source, event, ts, p, len, survey != NULL)) {
                last = ts;
            }
        }
        sync.flags = DMA_BUF_SYNC_END | DMA_BUF_SYNC_READ;
        if (ioctl(dma, DMA_BUF_IOCTL_SYNC, &sync) || pos > RING - 16)
            return -1;
        if (selected >= 0)
            return selected;
    }
    if (source == REGISTRY && !stopping)
        for (int i = 0; i < GROUP_COUNT; ++i)
            if (!seen[i])
                fprintf(stderr, "SSC direct registry %s no reply\n", groups[i]);
    return source < 0 && survey && !stopping ? NAME_COUNT : source;
}

static int channel(unsigned char *ring, int dma, uint8_t id[16], int source, unsigned seconds,
                   struct inventory *survey)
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
        /* A failed diagnostic lookup must not suppress a working sensor. */
        int requested = 0;
        for (int i = 0; i < NAME_COUNT; ++i) {
            if (request(ch, lookup, -1, names[i]))
                fprintf(stderr, "SSC direct %s lookup failed\n", names[i]);
            else if (is_light(i) || (survey && (is_vector(i) || i == PROX)))
                requested = 1;
        }
        if (!requested)
            goto done;
    } else if (source == REGISTRY) {
        for (int i = 0; i < GROUP_COUNT && !stopping; ++i) {
            if (request(ch, id, REGISTRY, groups[i]))
                goto done;
            usleep(140000);
        }
    } else if (request(ch, id, source, NULL)) {
        result = -2; /* This source refused its request. Still delete its channel. */
        goto done;
    }
    result = watch(ring, dma, source, seconds, id, survey);
done:
    {
        struct fastrpc_invoke_args del = BUFFER(&ch, 4);
        return invoke(4, 1, 0, &del) ? -1 : result;
    }
}

static int sample(unsigned seconds, int all, int display)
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
    struct inventory inventory = {0};
    int source = channel(ring, dma.fd, id, -1, discovery, (all || display) ? &inventory : NULL);
    if (display) {
        if (source == NAME_COUNT && !stopping && display_ready(&inventory))
            rc = 0;
    } else if (all && source == NAME_COUNT && !stopping) {
        const int targets[] = { ACCEL, GYRO, MAG, PROX, FRONT, REAR, REGISTRY };
        rc = 0;
        for (size_t i = 0; i < sizeof(targets)/sizeof(*targets) && !stopping; ++i) {
            int key = targets[i];
            if (!inventory.present[key])
                continue;
            if (key != REGISTRY && inventory.present[REGISTRY] &&
                !memcmp(inventory.ids[key], inventory.ids[REGISTRY], 16)) {
                fprintf(stderr, "SSC direct %s conflicts with registry\n", names[key]);
                rc = 2;
                continue;
            }
            fprintf(stderr, "SSC direct source %s\n", names[key]);
            int result = channel(ring, dma.fd, inventory.ids[key], key,
                                 key == REGISTRY ? 2 : seconds, &inventory);
            if (result != key) {
                fprintf(stderr, "SSC direct %s channel failed\n", names[key]);
                rc = 2;
                if (result != -2)
                    break;
            }
        }
    } else if (!all && is_light(source) && !stopping) {
        fprintf(stderr, "SSC direct source %s\n", names[source]);
        if (channel(ring, dma.fd, id, source, seconds, NULL) == source)
            rc = 0;
    } else {
        fprintf(stderr, "SSC direct discovery did not select a source\n");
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
    const char *survey = getenv("SALAMI_SSC_SURVEY");
    const char *display = getenv("SALAMI_SSC_DISPLAY");
    if (seconds < 2 || seconds > 3600 || rpc_fd < 3 ||
        (display && (strcmp(display, "1") || survey || !getenv("SALAMI_SSC_EARLY") || seconds != 15)) ||
        (survey && (strcmp(survey, "1") || seconds > 60)))
        exit(2);
    signal(SIGTERM, stop_sampling);
    signal(SIGINT, stop_sampling);
    struct timespec entered;
    if (survey && !clock_gettime(CLOCK_BOOTTIME, &entered))
        fprintf(stderr, "SSC direct worker boottime=%jd.%09ld s\n",
                (intmax_t)entered.tv_sec, entered.tv_nsec);
    /* Allow the reverse listener to finish initial registry service. */
    sleep(6);
    if (stopping)
        exit(2);
    if (hexagonrpc_open(rpc_fd, uri, &handle, sizeof(error), error)) {
        fprintf(stderr, "SSC direct open failed %.240s\n", error);
        exit(2);
    }
    int rc = sample(seconds, survey != NULL, display != NULL);
    hexagonrpc_close(rpc_fd, handle);
    if (display && !rc)
        fprintf(stderr, "SSC display discovery complete\n");
    exit(rc);
}
