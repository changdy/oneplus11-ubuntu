#include "mm-salami-ims-dial.h"

static const gchar number[] = "+12025550101";

static void
assert_tlv (QmiMessage  *message,
            guint8       tag,
            const void  *expected,
            gsize        size)
{
    const guint8 *data;
    guint16       length;

    data = qmi_message_get_raw_tlv (message, tag, &length);
    g_assert_nonnull (data);
    g_assert_cmpmem (data, length, expected, size);
}

static void
test_request (void)
{
    const guint8  audio[] = {3, 0, 0, 0, 0, 0, 0, 0};
    const guint8  video[8] = {0};
    const guint8  call_type = 2;
    g_autoptr(QmiMessage) request = NULL;
    g_autoptr(GError) error = NULL;

    g_assert_false (mm_salami_ims_dial_matches (NULL, number));
    g_assert_false (mm_salami_ims_dial_matches (number, "+12025550102"));
    g_assert_false (mm_salami_ims_dial_matches ("123", "123"));
    g_assert_false (mm_salami_ims_dial_matches ("12345678,9", "12345678,9"));
    g_assert_true (mm_salami_ims_dial_matches (number, number));

    request = mm_salami_ims_dial_message (42, 123, number, &error);
    g_assert_no_error (error);
    g_assert_nonnull (request);
    g_assert_cmpuint (qmi_message_get_service (request), ==, QMI_SERVICE_VOICE);
    g_assert_cmpuint (qmi_message_get_client_id (request), ==, 42);
    g_assert_cmpuint (qmi_message_get_transaction_id (request), ==, 123);
    g_assert_cmpuint (qmi_message_get_message_id (request), ==, 0x20);
    assert_tlv (request, 0x01, number, sizeof (number) - 1);
    assert_tlv (request, 0x10, &call_type, sizeof (call_type));
    assert_tlv (request, 0x18, audio, sizeof (audio));
    assert_tlv (request, 0x19, video, sizeof (video));
}

static void
test_result (void)
{
    g_autoptr(QmiMessage) request = NULL;
    g_autoptr(QmiMessage) success = NULL;
    g_autoptr(QmiMessage) failure = NULL;
    g_autoptr(QmiMessage) malformed = NULL;
    g_autoptr(GError) error = NULL;
    const guint8 returned_id = 7;
    guint8 call_id = 0;

    request = mm_salami_ims_dial_message (42, 123, number, &error);
    g_assert_no_error (error);
    g_assert_nonnull (request);

    success = qmi_message_response_new (request, QMI_PROTOCOL_ERROR_NONE);
    g_assert_true (qmi_message_add_raw_tlv (success, 0x10, &returned_id, sizeof (returned_id), &error));
    g_assert_true (mm_salami_ims_dial_read_call_id (success, &call_id, &error));
    g_assert_no_error (error);
    g_assert_cmpuint (call_id, ==, returned_id);

    failure = qmi_message_response_new (request, QMI_PROTOCOL_ERROR_INVALID_ARGUMENT);
    g_assert_false (mm_salami_ims_dial_read_call_id (failure, &call_id, &error));
    g_assert_error (error, QMI_PROTOCOL_ERROR, QMI_PROTOCOL_ERROR_INVALID_ARGUMENT);
    g_clear_error (&error);

    malformed = qmi_message_response_new (request, QMI_PROTOCOL_ERROR_NONE);
    g_assert_false (mm_salami_ims_dial_read_call_id (malformed, &call_id, &error));
    g_assert_error (error, QMI_CORE_ERROR, QMI_CORE_ERROR_INVALID_MESSAGE);
    g_clear_error (&error);

    g_assert_false (mm_salami_ims_dial_read_call_id (request, &call_id, &error));
    g_assert_error (error, QMI_CORE_ERROR, QMI_CORE_ERROR_INVALID_MESSAGE);
}

int
main (int argc, char **argv)
{
    g_test_init (&argc, &argv, NULL);
    g_test_add_func ("/salami/ims-dial/request", test_request);
    g_test_add_func ("/salami/ims-dial/result", test_result);
    return g_test_run ();
}
