/* Read-only metadata emitted for the published IMS DCM socket. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <strings.h>

static int dcm_socket = -1;

static unsigned int le16(const unsigned char *bytes)
{
    return (unsigned int)bytes[0] | (unsigned int)bytes[1] << 8;
}

static void request_fields(unsigned int message, const unsigned char *bytes, unsigned int length)
{
    if (message != 0x20 && message != 0x23 && message != 0x2e && message != 0x34)
        return;
    for (; length >= 3;) {
        unsigned int tag = bytes[0];
        unsigned int field_length = le16(bytes + 1);
        bytes += 3;
        length -= 3;
        if (field_length > length)
            break;
        /* Only print the small scalar flags. An address in 0x23 stays private. */
        if (message == 0x20) {
            /* Nested wds_spec ends with three u32 fields and two u16 profile IDs. */
            if (tag == 1 && field_length >= 17) {
                unsigned int text_length = field_length - 16;
                const unsigned char *fields = bytes + text_length;
                int ims = (text_length == 4 && bytes[0] == 3 && !strncasecmp((const char *)bytes + 1, "ims", 3)) ||
                          (text_length == 5 && le16(bytes) == 3 && !strncasecmp((const char *)bytes + 2, "ims", 3));
                uint32_t family = (uint32_t)le16(fields + 8) | (uint32_t)le16(fields + 10) << 16;
                fprintf(stderr, "DCM-TRACE activation ims-name=%s family=%" PRIu32 " profile-3gpp=%u profile-3gpp2=%u\n",
                        ims ? "yes" : "other", family, le16(fields + 12), le16(fields + 14));
            }
        } else if ((tag == 0x10 || tag == 0x11) && field_length == 1 && bytes[0] <= 2) {
            fprintf(stderr, "DCM-TRACE request message=0x%04x tlv=0x%02x size=%u flag=%u\n",
                    message, tag, field_length, (unsigned int)bytes[0]);
        } else if ((tag == 0x10 || tag == 0x11 || (tag == 1 && message == 0x34)) &&
                   (field_length == 4 || field_length == 8)) {
            uint64_t value = 0;
            for (unsigned int index = 0; index < field_length; ++index)
                value |= (uint64_t)bytes[index] << (index * 8);
            fprintf(stderr, "DCM-TRACE request message=0x%04x tlv=0x%02x size=%u flag=%" PRIu64 "\n",
                    message, tag, field_length, value);
        } else {
            fprintf(stderr, "DCM-TRACE request message=0x%04x tlv=0x%02x size=%u\n", message, tag, field_length);
        }
        bytes += field_length;
        length -= field_length;
    }
}

int qrtr_new_server(int sock, uint32_t service, uint16_t version, uint16_t instance)
{
    int (*publish)(int, uint32_t, uint16_t, uint16_t) = dlsym(RTLD_NEXT, "qrtr_new_server");
    if (!publish) {
        errno = ENOSYS;
        return -1;
    }
    int result = publish(sock, service, version, instance);
    if (service == 770) {
        int saved_errno = errno;
        if (result == 0)
            dcm_socket = sock;
        fprintf(stderr, "DCM-TRACE publish service=%" PRIu32 " version=%u instance=%u result=%d\n",
                service, (unsigned int)version, (unsigned int)instance, result);
        errno = saved_errno;
    }
    return result;
}

int qrtr_recvfrom(int sock, void *buf, unsigned int size, uint32_t *node, uint32_t *port)
{
    int (*receive)(int, void *, unsigned int, uint32_t *, uint32_t *) = dlsym(RTLD_NEXT, "qrtr_recvfrom");
    if (!receive) {
        errno = ENOSYS;
        return -1;
    }
    int result = receive(sock, buf, size, node, port);
    if (sock == dcm_socket && result >= 0 && node && port) {
        int saved_errno = errno;
        const unsigned char *bytes = buf;
        if (*port != UINT32_C(0xfffffffe) && result >= 7 && size >= 7) {
            unsigned int message = le16(bytes + 3);
            unsigned int length = le16(bytes + 5);
            fprintf(stderr, "DCM-TRACE RX node=%" PRIu32 " message=0x%04x flags=%u bytes=%d length_ok=%u\n",
                    *node, message, (unsigned int)bytes[0], result, (unsigned int)(length == (unsigned int)result - 7));
            if (*node == 0 && length == (unsigned int)result - 7 && size >= (unsigned int)result)
                request_fields(message, bytes + 7, length);
        }
        errno = saved_errno;
    }
    return result;
}

int qrtr_sendto(int sock, uint32_t node, uint32_t port, const void *buf, unsigned int size)
{
    int (*send)(int, uint32_t, uint32_t, const void *, unsigned int) = dlsym(RTLD_NEXT, "qrtr_sendto");
    if (!send) {
        errno = ENOSYS;
        return -1;
    }
    int result = send(sock, node, port, buf, size);
    if (sock == dcm_socket && node == 0 && port != UINT32_C(0xfffffffe) && size >= 7) {
        int saved_errno = errno;
        const unsigned char *bytes = buf;
        unsigned int message = le16(bytes + 3);
        unsigned int length = le16(bytes + 5);
        fprintf(stderr, "DCM-TRACE TX node=0 message=0x%04x flags=%u bytes=%u written=%d\n",
                message, (unsigned int)bytes[0], size, result);
        if (bytes[0] == 2 && length == size - 7 && length >= 7 && bytes[7] == 2 && le16(bytes + 8) == 4)
            fprintf(stderr, "DCM-TRACE reply message=0x%04x result=%u error=%u\n", message,
                    le16(bytes + 10), le16(bytes + 12));
        errno = saved_errno;
    }
    return result;
}
