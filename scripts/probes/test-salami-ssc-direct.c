/* Offline ARM64 tests. No phone or calibration files are used. */
#include <assert.h>
#include "../peripherals/salami-ssc-direct.c"

int main(void)
{
    uint8_t msg[48] = { 10, 13 };
    uint8_t id[16];
    int present;
    memcpy(msg + 2, "ambient_light", 13);
    assert(decode_id(msg, 16, id, &present) == FRONT && !present);
    uint8_t control[32] = { 10, 8, 'r','e','g','i','s','t','r','y', 18, 18, 9, 1, [21]=17, 2 };
    assert(decode_id(control, sizeof(control), id, &present) == REGISTRY && present);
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
