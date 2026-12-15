/* Offline ARM64 tests. No phone or calibration files are used. */
#include <assert.h>
#include <sys/ioctl.h>
static int mock_ioctl(int fd, unsigned long op, void *arg);
#define ioctl mock_ioctl
#include "../peripherals/salami-ssc-direct.c"
#undef ioctl

static int mock_ioctl(int fd, unsigned long op, void *arg)
{
    static int calls;
    struct dma_buf_sync *sync = arg;
    assert(fd == 7 && op == DMA_BUF_IOCTL_SYNC);
    assert(sync->flags == (DMA_BUF_SYNC_READ | (calls++ % 2 ? DMA_BUF_SYNC_END : DMA_BUF_SYNC_START)));
    return 0;
}

static void test_discovery(void)
{
    uint8_t ring[RING] = {0}, id[16];
    /* Delayed rear registration after a negative reply and two controls. */
    int keys[] = { REAR, REGISTRY, IRQ, REAR, FRONT };
    for (size_t i = 0; i < sizeof(keys) / sizeof(*keys); ++i) {
        uint8_t *p = ring + 80 * i;
        uint64_t ts = 1 + i;
        uint32_t fields[] = { SUID_EVENT, 64 };
        memcpy(p, &ts, 8);
        memcpy(p + 8, fields, 8);
        const char *name = names[keys[i]];
        size_t len = strlen(name);
        p[16] = 10;
        p[17] = len;
        memcpy(p + 18, name, len);
        if (i) {
            uint8_t suid[20] = { 18, 18, 9, i, [11]=17, 2 };
            memcpy(p + 18 + len, suid, sizeof(suid));
        }
    }
    assert(watch(ring, 7, -1, 1, id) == REAR && id[0] == 3);
}

int main(void)
{
    test_discovery();
    uint8_t msg[48] = { 10, 13 };
    uint8_t id[16];
    int present;
    memcpy(msg + 2, "ambient_light", 13);
    assert(decode_id(msg, 16, id, &present) == FRONT && !present);
    uint8_t control[32] = { 10, 8, 'r','e','g','i','s','t','r','y', 18, 18, 9, 1, [21]=17, 2 };
    assert(decode_id(control, sizeof(control), id, &present) == REGISTRY && present);
    uint8_t dae[32] = { 10, 23 };
    memcpy(dae + 2, "data_acquisition_engine", 23);
    assert(decode_id(dae, sizeof(dae), id, &present) == DAE && !present);
    uint8_t accel[32] = { 10, 5, 'a','c','c','e','l', 18, 18, 9, 1, [18]=17, 2 };
    assert(decode_id(accel, sizeof(accel), id, &present) == ACCEL && present);
    for (int key = 0; key < NAME_COUNT; ++key) {
        uint8_t reply[64] = { 10 };
        size_t len = strlen(names[key]) + 1;
        assert(len <= 32);
        reply[1] = len;
        memcpy(reply + 2, names[key], len);
        assert(decode_id(reply, sizeof(reply), id, &present) == key && !present);
        memcpy(reply + 2 + len, control + 10, 20);
        assert(decode_id(reply, sizeof(reply), id, &present) == key && present);
        assert(is_light(key) == (key == FRONT || key == REAR));
    }
    uint8_t rear[48] = { 10, 18, [20]=18,18,9,1, [31]=17,2 };
    memcpy(rear + 2, "ambient_light_rear", 18);
    assert(decode_id(rear, sizeof(rear), id, &present) == REAR && present);
    memcpy(msg + 15, (uint8_t[]){18, 18, 9}, 3);
    msg[26] = 17;
    assert(decode_id(msg, sizeof(msg), id, &present) < 0);
    msg[18] = 1;
    msg[34] = 2;
    for (int n = 0; n < 35; n++)
        assert(decode_id(msg, n, id, &present) < 0 || !present);
    assert(decode_id(msg, sizeof(msg), id, &present) == FRONT && present && id[0] == 1 && id[15] == 2);
    msg[2] = 'x';
    assert(decode_id(msg, sizeof(msg), id, &present) < 0);

    float lux;
    uint8_t event[16] = { 13, 0, 0, 0x80, 0x3f, 16, 3 };
    assert(decode_light(event, sizeof(event), &lux) && lux == 1);
    event[6] = 0;
    assert(!decode_light(event, sizeof(event), &lux));
    event[6] = 2;
    event[4] = 0x7f;
    assert(!decode_light(event, sizeof(event), &lux));
    uint8_t packed[16] = { 10, 4, 0, 0, 0, 0, 16, 1 };
    assert(decode_light(packed, sizeof(packed), &lux) && lux == 0);
    assert(!decode_light(packed, 4, &lux));

    uint32_t req[] = { 7, RING };
    uint64_t out[2] = {0};
    struct fastrpc_io_buffer inbuf = { .s=sizeof(req), .p=req };
    struct fastrpc_io_buffer outbuf = { .s=sizeof(out), .p=out };
    assert(als_share(NULL, &inbuf, &outbuf) == AEE_EBADPARM);
    local_addr = 1;
    remote_addr = 2;
    atomic_store(&ring_fd, 7);
    assert(!als_share(NULL, &inbuf, &outbuf));
    assert(out[0] == 1 && out[1] == 2);
    req[0]++;
    assert(als_share(NULL, &inbuf, &outbuf) == AEE_EBADPARM);
    req[0]--;
    req[1]++;
    assert(als_share(NULL, &inbuf, &outbuf) == AEE_EBADPARM);
    puts("Direct channel SUID, events and private buffer checks passed");
    return 0;
}
