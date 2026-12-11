/* SPDX-License-Identifier: GPL-2.0-only */
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <linux/nfc.h>
#include <netlink/attr.h>
#include <netlink/genl/ctrl.h>
#include <netlink/genl/genl.h>
#include <netlink/msg.h>
#include <netlink/netlink.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <time.h>

struct discovery {
    uint32_t index;
    uint32_t protocols;
    bool got_device;
    bool powered;
    bool found;
    unsigned int tags;
};

struct reply {
    bool dump;
    bool done;
    int error;
};

static const struct nla_policy nfc_policy[NFC_ATTR_MAX + 1] = {
    [NFC_ATTR_DEVICE_INDEX] = { .type = NLA_U32 },
    [NFC_ATTR_PROTOCOLS] = { .type = NLA_U32 },
    [NFC_ATTR_DEVICE_POWERED] = { .type = NLA_U8 },
    [NFC_ATTR_TARGET_INDEX] = { .type = NLA_U32 },
    [NFC_ATTR_TARGET_NFCID1] = { .minlen = 1, .maxlen = NFC_NFCID1_MAXSIZE },
    [NFC_ATTR_TARGET_SENSB_RES] = { .maxlen = NFC_SENSB_RES_MAXSIZE },
    [NFC_ATTR_TARGET_SENSF_RES] = { .maxlen = NFC_SENSF_RES_MAXSIZE },
    [NFC_ATTR_TARGET_ISO15693_UID] = {
        .minlen = NFC_ISO15693_UID_MAXSIZE, .maxlen = NFC_ISO15693_UID_MAXSIZE,
    },
};

static const char *const protocols[] = {
    [NFC_PROTO_JEWEL] = "Jewel",
    [NFC_PROTO_MIFARE] = "MIFARE",
    [NFC_PROTO_FELICA] = "FeliCa",
    [NFC_PROTO_ISO14443] = "ISO14443-A",
    [NFC_PROTO_ISO14443_B] = "ISO14443-B",
    [NFC_PROTO_ISO15693] = "ISO15693",
};

static volatile sig_atomic_t interrupted;

static void interrupt(int signal_number)
{
    (void)signal_number;
    interrupted = 1;
}

static int on_error(struct sockaddr_nl *address, struct nlmsgerr *msg, void *data)
{
    struct reply *reply = data;

    (void)address;
    reply->error = -nl_syserr2nlerr(-msg->error);
    reply->done = true;
    return NL_STOP;
}

static int on_ack(struct nl_msg *msg, void *data)
{
    struct reply *reply = data;

    (void)msg;
    if (reply->dump)
        return NL_SKIP;
    reply->done = true;
    return NL_STOP;
}

static int on_finish(struct nl_msg *msg, void *data)
{
    struct nlmsghdr *header = nlmsg_hdr(msg);
    struct reply *reply = data;
    int error = 0;

    if (nlmsg_datalen(header) >= (int)sizeof(error))
        memcpy(&error, nlmsg_data(header), sizeof(error));
    if (error < 0)
        reply->error = -nl_syserr2nlerr(-error);
    reply->done = true;
    return NL_STOP;
}

static int request(struct nl_sock *sock, int family, uint8_t command,
                   struct discovery *device, nl_recvmsg_msg_cb_t record)
{
    struct reply reply = { .dump = command == NFC_CMD_GET_TARGET };
    struct nl_msg *msg = nlmsg_alloc();
    struct nl_cb *callbacks = nl_cb_alloc(NL_CB_DEFAULT);
    int result = -NLE_NOMEM;

    if (!msg || !callbacks)
        goto out;
    result = -NLE_MSGSIZE;
    if (!genlmsg_put(msg, NL_AUTO_PORT, NL_AUTO_SEQ, family, 0,
                     reply.dump ? NLM_F_DUMP : 0, command, NFC_GENL_VERSION) ||
        nla_put_u32(msg, NFC_ATTR_DEVICE_INDEX, device->index) ||
        (command == NFC_CMD_START_POLL &&
         nla_put_u32(msg, NFC_ATTR_IM_PROTOCOLS, device->protocols)))
        goto out;

    nl_cb_err(callbacks, NL_CB_CUSTOM, on_error, &reply);
    nl_cb_set(callbacks, NL_CB_ACK, NL_CB_CUSTOM, on_ack, &reply);
    nl_cb_set(callbacks, NL_CB_FINISH, NL_CB_CUSTOM, on_finish, &reply);
    if (record)
        nl_cb_set(callbacks, NL_CB_VALID, NL_CB_CUSTOM, record, device);
    result = nl_send_auto(sock, msg);
    if (result < 0)
        goto out;
    while (!reply.done) {
        result = nl_recvmsgs(sock, callbacks);
        if (result < 0 && result != -NLE_INTR)
            goto out;
    }
    result = reply.error;
out:
    if (callbacks)
        nl_cb_put(callbacks);
    nlmsg_free(msg);
    return result;
}

static int record_device(struct nl_msg *msg, void *data)
{
    struct discovery *device = data;
    struct nlattr *fields[NFC_ATTR_MAX + 1];

    if (genlmsg_parse(nlmsg_hdr(msg), 0, fields, NFC_ATTR_MAX, nfc_policy) ||
        !fields[NFC_ATTR_DEVICE_INDEX] || !fields[NFC_ATTR_PROTOCOLS] ||
        !fields[NFC_ATTR_DEVICE_POWERED])
        return -NLE_MISSING_ATTR;
    if (nla_get_u32(fields[NFC_ATTR_DEVICE_INDEX]) != device->index)
        return -NLE_INVAL;
    device->protocols = nla_get_u32(fields[NFC_ATTR_PROTOCOLS]) &
                        ~NFC_PROTO_NFC_DEP_MASK;
    device->powered = nla_get_u8(fields[NFC_ATTR_DEVICE_POWERED]);
    device->got_device = true;
    return NL_OK;
}

static void report_identifier(const char *name, const struct nlattr *field, int length)
{
    const unsigned char *bytes = nla_data(field);

    printf(" %s=", name);
    for (int i = 0; i < length; i++)
        printf("%02x", bytes[i]);
}

static int record_target(struct nl_msg *msg, void *data)
{
    struct discovery *device = data;
    struct nlattr *fields[NFC_ATTR_MAX + 1];
    const struct nlattr *nfcid1, *uid, *sensb, *sensf;
    uint32_t mask;

    if (genlmsg_parse(nlmsg_hdr(msg), 0, fields, NFC_ATTR_MAX, nfc_policy) ||
        !fields[NFC_ATTR_TARGET_INDEX] || !fields[NFC_ATTR_PROTOCOLS])
        return -NLE_MISSING_ATTR;
    mask = nla_get_u32(fields[NFC_ATTR_PROTOCOLS]) & device->protocols;
    if (!mask)
        return NL_SKIP;
    printf("NFC target nfc%u/tag%u:", device->index,
           nla_get_u32(fields[NFC_ATTR_TARGET_INDEX]));
    for (size_t i = 0; i < sizeof(protocols) / sizeof(protocols[0]); i++) {
        if (protocols[i] && (mask & (1U << i)))
            printf(" %s", protocols[i]);
    }
    nfcid1 = fields[NFC_ATTR_TARGET_NFCID1];
    uid = fields[NFC_ATTR_TARGET_ISO15693_UID];
    sensb = fields[NFC_ATTR_TARGET_SENSB_RES];
    sensf = fields[NFC_ATTR_TARGET_SENSF_RES];
    if (nfcid1)
        report_identifier("NFCID1", nfcid1, nla_len(nfcid1));
    else if (uid)
        report_identifier("UID", uid, NFC_ISO15693_UID_MAXSIZE);
    /* NCI omits the response code, leaving NFCID0/NFCID2 at the start. */
    else if ((mask & NFC_PROTO_ISO14443_B_MASK) && sensb &&
             (nla_len(sensb) == 11 || nla_len(sensb) == 12))
        report_identifier("NFCID0", sensb, 4);
    else if ((mask & NFC_PROTO_FELICA_MASK) && sensf &&
             (nla_len(sensf) == 16 || nla_len(sensf) == 18))
        report_identifier("NFCID2", sensf, NFC_NFCID2_MAXSIZE);
    putchar('\n');
    device->tags++;
    return NL_OK;
}

static int on_event(struct nl_msg *msg, void *data)
{
    struct discovery *device = data;
    struct nlmsghdr *header = nlmsg_hdr(msg);
    struct nlattr *fields[NFC_ATTR_MAX + 1];

    if (!genlmsg_valid_hdr(header, 0) ||
        genlmsg_hdr(header)->cmd != NFC_EVENT_TARGETS_FOUND ||
        genlmsg_parse(header, 0, fields, NFC_ATTR_MAX, nfc_policy) ||
        !fields[NFC_ATTR_DEVICE_INDEX])
        return NL_SKIP;
    if (nla_get_u32(fields[NFC_ATTR_DEVICE_INDEX]) == device->index)
        device->found = true;
    return NL_OK;
}

static int64_t elapsed_ms(void)
{
    struct timespec now;

    clock_gettime(CLOCK_MONOTONIC, &now);
    return (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

static int wait_for_target(struct nl_sock *events, struct discovery *device, int seconds)
{
    struct pollfd fd = { .fd = nl_socket_get_fd(events), .events = POLLIN };
    int64_t deadline = elapsed_ms() + (int64_t)seconds * 1000;
    int64_t remaining;

    while (!device->found && !interrupted && (remaining = deadline - elapsed_ms()) > 0) {
        int ready = poll(&fd, 1, (int)remaining);

        if (!ready)
            break;
        if (ready < 0) {
            if (errno == EINTR)
                continue;
            return -nl_syserr2nlerr(errno);
        }
        if (!(fd.revents & POLLIN))
            return -NLE_FAILURE;
        ready = nl_recvmsgs_default(events);
        if (ready < 0 && ready != -NLE_AGAIN && ready != -NLE_INTR)
            return ready;
    }
    return interrupted ? -NLE_INTR : 0;
}

static int get_number(const char *input, uint32_t maximum, uint32_t *number)
{
    char *end;
    unsigned long value;

    if (*input < '0' || *input > '9')
        return -1;
    errno = 0;
    value = strtoul(input, &end, 10);
    if (errno || *end || value > maximum)
        return -1;
    *number = (uint32_t)value;
    return 0;
}

int main(int argc, char **argv)
{
    struct nl_sock *control = NULL, *events = NULL;
    struct discovery device = { 0 };
    struct sigaction signal_action = { .sa_handler = interrupt };
    const struct timeval timeout = { .tv_sec = 3 };
    uint32_t seconds;
    bool owns_power = false, polling = false;
    int family, group, status, cleanup;

    if (argc != 3 || strncmp(argv[1], "nfc", 3) ||
        get_number(argv[1] + 3, UINT32_MAX, &device.index) ||
        get_number(argv[2], 40, &seconds) || !seconds) {
        fprintf(stderr, "Usage: %s nfcINDEX SECONDS\n", argv[0]);
        return 2;
    }
    sigemptyset(&signal_action.sa_mask);
    sigaction(SIGINT, &signal_action, NULL);
    sigaction(SIGTERM, &signal_action, NULL);
    sigaction(SIGHUP, &signal_action, NULL);

    status = -NLE_NOMEM;
    control = nl_socket_alloc();
    events = nl_socket_alloc();
    if (!control || !events)
        goto out;
    if ((status = genl_connect(control)) < 0 || (status = genl_connect(events)) < 0)
        goto out;
    if (setsockopt(nl_socket_get_fd(control), SOL_SOCKET, SO_RCVTIMEO,
                   &timeout, sizeof(timeout))) {
        status = -nl_syserr2nlerr(errno);
        goto out;
    }
    family = genl_ctrl_resolve(control, NFC_GENL_NAME);
    status = family;
    if (family < 0)
        goto out;
    group = genl_ctrl_resolve_grp(control, NFC_GENL_NAME, NFC_GENL_MCAST_EVENT_NAME);
    status = group;
    if (group < 0)
        goto out;
    nl_socket_disable_seq_check(events);
    nl_socket_modify_cb(events, NL_CB_VALID, NL_CB_CUSTOM, on_event, &device);
    if ((status = nl_socket_set_nonblocking(events)) < 0 ||
        (status = nl_socket_add_membership(events, group)) < 0)
        goto out;

    status = request(control, family, NFC_CMD_GET_DEVICE, &device, record_device);
    if (status || !device.got_device || !device.protocols || device.powered) {
        if (!status)
            status = device.powered ? -NLE_BUSY : -NLE_NOADDR;
        goto out;
    }
    status = request(control, family, NFC_CMD_DEV_UP, &device, NULL);
    if (status)
        goto out;
    owns_power = true;
    status = request(control, family, NFC_CMD_START_POLL, &device, NULL);
    if (status)
        goto out;
    polling = true;
    printf("NFC initiator discovery started on nfc%u\n", device.index);
    fflush(stdout);
    status = wait_for_target(events, &device, seconds);
    if (!status && device.found) {
        polling = false;
        status = request(control, family, NFC_CMD_GET_TARGET, &device, record_target);
    }
    if (!status && !device.tags)
        puts("NFC discovery window ended without a tag");

out:
    if (polling)
        request(control, family, NFC_CMD_STOP_POLL, &device, NULL);
    if (owns_power) {
        cleanup = request(control, family, NFC_CMD_DEV_DOWN, &device, NULL);
        if (cleanup) {
            fprintf(stderr, "NFC controller shutdown: %s\n", nl_geterror(cleanup));
            if (!status)
                status = cleanup;
        } else {
            puts("NFC controller powered down");
        }
    }
    if (status)
        fprintf(stderr, "NFC identification: %s\n", nl_geterror(status));
    if (events)
        nl_socket_free(events);
    if (control)
        nl_socket_free(control);
    return status ? 1 : 0;
}
