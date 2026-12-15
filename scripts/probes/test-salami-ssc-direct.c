/* Offline ARM64 tests. No phone or calibration files are used. */
#include <assert.h>
#include <sys/ioctl.h>
static int mock_ioctl(int fd, unsigned long op, void *arg);
#define ioctl mock_ioctl
#include "../peripherals/salami-ssc-direct.c"
#undef ioctl

static uint8_t wire[80];
static size_t wire_size;

static int mock_ioctl(int fd, unsigned long op, void *arg)
{
    if (op == FASTRPC_IOCTL_INVOKE) {
        struct fastrpc_invoke *call = arg;
        assert(fd == rpc_fd && call->sc == 0x03020000);
        struct fastrpc_invoke_args *a = (void *)(uintptr_t)call->args;
        uint32_t *hdr = (void *)(uintptr_t)a[0].ptr;
        assert(a[0].length == 8 && hdr[0] == 9 && hdr[1] == a[1].length);
        wire_size = hdr[1];
        assert(wire_size >= 38 && wire_size <= sizeof(wire));
        memcpy(wire, (void *)(uintptr_t)a[1].ptr, wire_size);
        assert(wire[2] == wire_size-3 && wire[35] == wire_size-36 && wire[37] == wire_size-38);
        return 0;
    }
    static int calls;
    struct dma_buf_sync *sync = arg;
    assert(fd == 7 && op == DMA_BUF_IOCTL_SYNC);
    assert(sync->flags == (DMA_BUF_SYNC_READ | (calls++ % 2 ? DMA_BUF_SYNC_END : DMA_BUF_SYNC_START)));
    return 0;
}

static void test_requests(void)
{
    uint8_t id[16] = {7, [8]=8};
    assert(!request(9, lookup, -1, "mag"));
    assert(wire_size == 47 && wire[4] == 0 && wire[5] == 2);
    assert(!memcmp(wire+38, (uint8_t[]){10,3,'m','a','g',16,1,24,0}, 9));
    assert(!request(9, id, GYRO, NULL));
    assert(wire_size == 43 && wire[4] == 1 && wire[5] == 2);
    assert(!memcmp(wire+38, (uint8_t[]){13,0,0,32,65}, 5));
    assert(!request(9, id, PROX, NULL));
    assert(wire_size == 38 && wire[4] == 2 && wire[5] == 2);
    assert(request(9, id, REGISTRY, NULL));
    assert(request(9, id, IRQ, NULL));
    assert(request(9, id, GYRO, "sns_irq"));
    for (int i = 0; i < GROUP_COUNT; ++i) {
        size_t n = strlen(groups[i]) + 1;
        assert(!request(9, id, REGISTRY, groups[i]));
        assert(wire_size == 40+n && wire[4] == 0 && wire[5] == 2);
        assert(wire[13] == 7 && wire[22] == 8 && wire[38] == 10 && wire[39] == n);
        assert(!memcmp(wire+40, groups[i], n));
        uint8_t reply[192] = {0};
        size_t bytes;
        memcpy(reply, wire+38, n+2);
        reply[n+2] = 18;
        assert(registry_group(reply, n+4, &bytes) == i && bytes == 0);
        reply[n+3] = 0x80;
        reply[n+4] = 1;
        assert(registry_group(reply, n+133, &bytes) == i && bytes == 128);
        for (size_t j = 0; j < n+133; ++j)
            assert(registry_group(reply, j, &bytes) < 0);
        reply[2] = '?';
        assert(registry_group(reply, sizeof(reply), &bytes) < 0);
    }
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
    assert(watch(ring, 7, -1, 1, id, NULL) == REAR && id[0] == 3);
    struct inventory survey = {0};
    assert(watch(ring, 7, -1, 1, id, &survey) == NAME_COUNT);
    assert(survey.present[REAR] && survey.ids[REAR][0] == 3);
    assert(survey.present[FRONT] && survey.ids[FRONT][0] == 4);
    assert(survey.present[IRQ] && !survey.present[ACCEL]);
}

int main(void)
{
    assert(within_window(NULL, 0, 120));
    assert(within_window("1", 0, 27));
    assert(!within_window("1", 0, 28));
    assert(!within_window("1", -1, 1));
    assert(!within_window("0", 0, 1));
    test_requests();
    test_discovery();
    struct inventory sensors = {0};
    sensors.present[REAR] = sensors.present[ACCEL] = 1;
    sensors.ids[ACCEL][0] = 1;
    sensors.ids[REAR][0] = 2;
    assert(!display_ready(&sensors));
    sensors.present[FRONT] = 1;
    sensors.ids[FRONT][0] = 1;
    assert(!display_ready(&sensors));
    sensors.ids[FRONT][0] = 3;
    assert(display_ready(&sensors));
    sensors.present[REGISTRY] = 1;
    sensors.ids[REGISTRY][0] = 3;
    assert(!display_ready(&sensors));
    sensors.ids[REGISTRY][0] = 4;
    sensors.present[ACCEL] = 0;
    assert(!display_ready(&sensors));
    float v[3];
    uint8_t xyz[] = { 10,12,0,0,0x80,0xbf,0,0,0,0,0,0,0x80,0x3f,16,2 };
    assert(decode_sample(xyz, sizeof(xyz), v, 3) == 2);
    assert(v[0] == -1 && v[1] == 0 && v[2] == 1);
    assert(!decode_sample(xyz, sizeof(xyz)-1, v, 3));
    xyz[5] = 0xff;
    assert(!decode_sample(xyz, sizeof(xyz), v, 3));
    uint8_t separate[] = { 13,0,0,0,0,13,0,0,0,0,13,0,0,0x80,0xbf,16,3 };
    assert(decode_sample(separate, sizeof(separate), v, 3) == 3 && v[2] == -1);
    assert(!decode_sample(separate + 5, sizeof(separate)-5, v, 3));
    uint8_t proximity[] = { 8,0,16,0xa0,1,24,1 };
    unsigned near = 0;
    assert(decode_proximity(proximity, sizeof(proximity), &near) == 1 && near == 0);
    proximity[1] = 1;
    assert(decode_proximity(proximity, sizeof(proximity), &near) == 1 && near == 1);
    proximity[1] = 2;
    assert(!decode_proximity(proximity, sizeof(proximity), &near));
    proximity[1] = 1;
    proximity[6] = 0;
    assert(!decode_proximity(proximity, sizeof(proximity), &near));
    assert(!decode_proximity(proximity, 4, &near));
    assert(!report_sample(PROX, SENSOR_EVENT, 1, separate, sizeof(separate), 1));
    assert(!report_sample(IRQ, SENSOR_EVENT, 1, separate, sizeof(separate), 1));
    assert(!report_sample(ACCEL, SENSOR_EVENT, 1, separate, sizeof(separate), 0));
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
