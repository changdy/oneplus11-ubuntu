#define _DEFAULT_SOURCE
#include <gio/gio.h>
#include <libqmi-glib.h>
#include <poll.h>
#include <unistd.h>

typedef GObject MMBroadbandModemQmi;
typedef struct {
    MMBroadbandModemQmi *self;
    QmiClientWms *client;
    QmiWmsStorageType storage;
    guint32 memory_index;
    QmiWmsMessageMode message_mode;
} IndicationRawReadContext;
#define MM_IFACE_MODEM_MESSAGING(self) (self)
#define mm_obj_dbg(self, ...) ((void) (self))
#define MM_BASE_SMS_DEFAULT_SEND_TIMEOUT 3
#define SMS_PART_INVALID_INDEX G_MAXUINT

static unsigned received;
static unsigned completed;

static void
add_new_read_sms_part (GObject *self, QmiWmsStorageType storage, guint index,
                       QmiWmsMessageTagType tag, QmiWmsMessageFormat format,
                       gboolean new_message, GArray *raw_data)
{
    g_assert (G_IS_OBJECT (self));
    g_assert_cmpuint (storage, ==, QMI_WMS_STORAGE_TYPE_NONE);
    g_assert_cmpuint (index, ==, SMS_PART_INVALID_INDEX);
    g_assert_cmpuint (tag, ==, QMI_WMS_MESSAGE_TAG_TYPE_MT_NOT_READ);
    g_assert_cmpuint (format, ==, QMI_WMS_MESSAGE_FORMAT_GSM_WCDMA_POINT_TO_POINT);
    g_assert_true (new_message);
    g_assert_cmpuint (raw_data->len, ==, 1);
    received++;
}

static void
wms_send_ack_ready (QmiClientWms *client, GAsyncResult *result, GObject *self)
{
    g_autoptr(GError) error = NULL;
    g_autoptr(QmiMessageWmsSendAckOutput) output = NULL;
    output = qmi_client_wms_send_ack_finish (client, result, &error);
    g_assert_no_error (error);
    g_assert_nonnull (output);
    g_assert_true (qmi_message_wms_send_ack_output_get_result (output, &error));
    g_assert_no_error (error);
    completed++;
    g_object_unref (self);
}

static void
wms_indication_raw_read_ready (QmiClientWms *client, GAsyncResult *result, IndicationRawReadContext *ctx)
{
    (void) client;
    (void) result;
    (void) ctx;
    g_error ("Unexpected stored message in transfer-route fixture");
}

#include "candidate-messaging-handler.c"

static void
store_result (GObject *object, GAsyncResult *result, gpointer data)
{
    GAsyncResult **result_out = data;
    (void) object;
    *result_out = g_object_ref (result);
}

static QmiIndicationWmsEventReportOutput *
event_for (int ims, QmiWmsAckIndicator indicator)
{
    const guint8 notification[] = {0x04, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00};
    const guint8 transfer[] = {indicator, 0x78, 0x56, 0x34, 0x12,
                               QMI_WMS_MESSAGE_FORMAT_GSM_WCDMA_POINT_TO_POINT, 1, 0, 0};
    g_autoptr(GByteArray) bytes = g_byte_array_new ();
    g_autoptr(GError) error = NULL;
    g_autoptr(QmiMessage) event = NULL;
    QmiIndicationWmsEventReportOutput *output;

    g_byte_array_append (bytes, notification, sizeof notification);
    event = qmi_message_new_from_data (QMI_SERVICE_WMS, 7, bytes, &error);
    g_assert_no_error (error);
    g_assert_true (qmi_message_add_raw_tlv (event, 0x11, transfer, sizeof transfer, &error));
    if (ims >= 0) {
        const guint8 value = ims;
        g_assert_true (qmi_message_add_raw_tlv (event, 0x16, &value, 1, &error));
    }
    g_assert_no_error (error);
    output = qmi_indication_wms_event_report_indication_parse (event, &error);
    g_assert_no_error (error);
    g_assert_nonnull (output);
    return output;
}

static void
check_wire (int master, int ims)
{
    const guint8 expected[] = {0x78, 0x56, 0x34, 0x12, QMI_WMS_MESSAGE_PROTOCOL_WCDMA, 1};
    g_autoptr(GByteArray) bytes = g_byte_array_new ();
    g_autoptr(GError) error = NULL;
    g_autoptr(QmiMessage) request = NULL;
    g_autoptr(QmiMessage) reply = NULL;
    struct pollfd incoming = {master, POLLIN, 0};
    guint8 frame[128];
    ssize_t n;
    guint16 size;
    gsize length;
    const guint8 *field;
    const guint8 *data;

    do {
        g_assert_cmpint (poll (&incoming, 1, 1500), ==, 1);
        n = read (master, frame, sizeof frame);
        g_assert_cmpint (n, >, 0);
        g_byte_array_append (bytes, frame, n);
        request = qmi_message_new_from_raw (bytes, &error);
        g_assert_no_error (error);
    } while (!request);
    g_assert_cmpuint (bytes->len, ==, 0);
    g_assert_cmpuint (qmi_message_get_service (request), ==, QMI_SERVICE_WMS);
    g_assert_cmpuint (qmi_message_get_message_id (request), ==, 0x37);
    g_assert_cmpuint (qmi_message_get_client_id (request), ==, 7);
    field = qmi_message_get_raw_tlv (request, 0x01, &size);
    g_assert_nonnull (field);
    g_assert_cmpmem (field, size, expected, sizeof expected);
    field = qmi_message_get_raw_tlv (request, 0x12, &size);
    if (ims < 0)
        g_assert_null (field);
    else {
        g_assert_nonnull (field);
        g_assert_cmpuint (size, ==, 1);
        g_assert_cmpuint (field[0], ==, ims);
    }
    reply = qmi_message_response_new (request, QMI_PROTOCOL_ERROR_NONE);
    data = qmi_message_get_raw (reply, &length, &error);
    g_assert_no_error (error);
    g_assert_cmpint (write (master, data, length), ==, length);
}

int
main (int argc, char **argv)
{
    g_autoptr(GError) error = NULL;
    g_autoptr(GFile) tty = NULL;
    g_autoptr(QmiDevice) device = NULL;
    g_autoptr(QmiClient) client = NULL;
    g_autoptr(GObject) modem = g_object_new (G_TYPE_OBJECT, NULL);
    g_autoptr(GAsyncResult) result = NULL;
    gboolean stock;
    int master;

    g_assert_cmpint (argc, ==, 4);
    stock = g_str_equal (argv[3], "stock");
    g_assert_true (stock || g_str_equal (argv[3], "candidate"));
    master = g_ascii_strtoll (argv[1], NULL, 10);
    tty = g_file_new_for_path (argv[2]);
    g_async_initable_new_async (QMI_TYPE_DEVICE, G_PRIORITY_DEFAULT, NULL, store_result, &result,
                               QMI_DEVICE_FILE, tty, QMI_DEVICE_NO_FILE_CHECK, TRUE, NULL);
    while (!result)
        g_main_context_iteration (NULL, TRUE);
    device = qmi_device_new_finish (result, &error);
    g_assert_no_error (error);
    g_assert_nonnull (device);
    g_clear_object (&result);
    qmi_device_open (device, QMI_DEVICE_OPEN_FLAGS_NONE, 3, NULL, store_result, &result);
    while (!result)
        g_main_context_iteration (NULL, TRUE);
    g_assert_true (qmi_device_open_finish (device, result, &error));
    g_assert_no_error (error);
    client = g_object_new (QMI_TYPE_CLIENT_WMS, QMI_CLIENT_DEVICE, device,
                           QMI_CLIENT_SERVICE, QMI_SERVICE_WMS, QMI_CLIENT_CID, 7, NULL);
    for (int ims = -1; ims <= 1; ims++) {
        g_autoptr(QmiIndicationWmsEventReportOutput) output = event_for (ims, QMI_WMS_ACK_INDICATOR_SEND);
        messaging_event_report_indication_cb ((QmiClientNas *) client, output, modem);
        while (g_main_context_pending (NULL))
            g_main_context_iteration (NULL, FALSE);
        check_wire (master, stock ? -1 : ims);
        while (completed < (unsigned) (ims + 2))
            g_main_context_iteration (NULL, TRUE);
        g_print ("%s WMS Event Report IMS=%s, Send Ack IMS=%s\n", argv[3],
                 ims < 0 ? "absent" : ims ? "true" : "false",
                 stock || ims < 0 ? "absent" : ims ? "true" : "false");
    }
    g_autoptr(QmiIndicationWmsEventReportOutput) no_ack = event_for (1, QMI_WMS_ACK_INDICATOR_DO_NOT_SEND);
    messaging_event_report_indication_cb ((QmiClientNas *) client, no_ack, modem);
    while (g_main_context_pending (NULL))
        g_main_context_iteration (NULL, FALSE);
    struct pollfd incoming = {master, POLLIN, 0};
    g_assert_cmpint (poll (&incoming, 1, 150), ==, 0);
    g_assert_cmpuint (received, ==, 4);
    g_assert_cmpuint (completed, ==, 3);
    g_print ("ACK not requested: no wire acknowledgement, inbound event still delivered\n");
    close (master);
    return 0;
}
