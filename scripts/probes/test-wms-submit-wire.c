/* Offline only. The launcher passes a private pseudo-terminal and emulates WMS. */
#include <gio/gio.h>
#include <libqmi-glib.h>
#define _LIBMM_INSIDE_MM
#include <libmm-glib.h>
#include "mm-log-test.h"
#include "mm-sms-part-3gpp.h"
#include "mm-sms-part-cdma.h"

typedef GObject MMSmsQmi;
#define MM_BASE_SMS_DEFAULT_SEND_TIMEOUT 3
static int rp, tp;

#undef mm_obj_warn
#define mm_obj_warn(obj, fmt, r, rs, t, ts) do { (void) (obj); rp = (r); tp = (t); } while (0)
#include "submit-handler.c"

static void
sms_send_next_part (GTask *task)
{
    SmsSendContext *ctx = g_task_get_task_data (task);
    g_assert_null (ctx->current);
    g_task_return_boolean (task, TRUE);
    g_object_unref (task);
}

static void
ready (GObject *object, GAsyncResult *result, gpointer data)
{
    *(GAsyncResult **) data = g_object_ref (result);
}

int
main (int argc, char **argv)
{
    g_autoptr(GError) error = NULL;
    g_autoptr(GAsyncResult) result = NULL;
    g_autoptr(GFile) tty = NULL;
    g_autoptr(QmiDevice) device = NULL;
    g_autoptr(QmiClient) client = NULL;
    g_autoptr(GObject) sms = g_object_new (G_TYPE_OBJECT, NULL);
    const int codes[] = {54, 56, 0};

    g_assert_cmpint (argc, ==, 2);
    g_assert_true (g_str_has_prefix (argv[1], "/dev/pts/"));
    tty = g_file_new_for_path (argv[1]);
    g_async_initable_new_async (QMI_TYPE_DEVICE, G_PRIORITY_DEFAULT, NULL, ready, &result,
                                QMI_DEVICE_FILE, tty, QMI_DEVICE_NO_FILE_CHECK, TRUE, NULL);
    while (!result)
        g_main_context_iteration (NULL, TRUE);
    device = qmi_device_new_finish (result, &error);
    g_assert_no_error (error);
    g_clear_object (&result);
    qmi_device_open (device, QMI_DEVICE_OPEN_FLAGS_NONE, 3, NULL, ready, &result);
    while (!result)
        g_main_context_iteration (NULL, TRUE);
    g_assert_true (qmi_device_open_finish (device, result, &error));
    g_clear_object (&result);
    client = g_object_new (QMI_TYPE_CLIENT_WMS, QMI_CLIENT_DEVICE, device,
                           QMI_CLIENT_SERVICE, QMI_SERVICE_WMS, QMI_CLIENT_CID, 7, NULL);

    for (guint i = 0; i < G_N_ELEMENTS (codes); i++) {
        g_autoptr(MMSmsPart) part = mm_sms_part_new (SMS_PART_INVALID_INDEX, MM_SMS_PDU_TYPE_SUBMIT);
        GList one = {.data = part};
        SmsSendContext ctx = {.client = QMI_CLIENT_WMS (client), .current = &one};
        GTask *task = g_task_new (sms, NULL, ready, &result);

        mm_sms_part_set_number (part, "10001");
        mm_sms_part_set_text (part, "101");
        mm_sms_part_set_encoding (part, MM_SMS_ENCODING_GSM7);
        rp = tp = -1;
        g_task_set_task_data (task, &ctx, NULL);
        sms_send_generic (task);
        while (!result)
            g_main_context_iteration (NULL, TRUE);
        gboolean success = g_task_propagate_boolean (G_TASK (result), &error);
        g_assert_cmpint (success, ==, codes[i] == 0);
        if (codes[i]) {
            g_assert_error (error, QMI_PROTOCOL_ERROR, codes[i]);
            g_assert_nonnull (strstr (error->message, "Couldn't write SMS part"));
        } else {
            g_assert_no_error (error);
            g_assert_cmpuint (mm_sms_part_get_message_reference (part), ==, 67);
        }
        g_assert_cmpint (rp, ==, codes[i] == 54 ? 127 : -1);
        g_assert_cmpint (tp, ==, codes[i] == 54 ? 0 : -1);
        g_print ("simulated WMS %d: success=%d RP=%d TP=%d (-1 absent)\n", codes[i], success, rp, tp);
        g_clear_object (&result);
        g_clear_error (&error);
    }
    return 0;
}
