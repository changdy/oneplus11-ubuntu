/* Wire format from the PHB110 COS15 VOICE v02 Dial Call IDL and QCRIL. */
#ifndef MM_SALAMI_IMS_DIAL_H
#define MM_SALAMI_IMS_DIAL_H

#include <string.h>
#include <libqmi-glib.h>

static inline gboolean
mm_salami_ims_dial_matches (const gchar *configured, const gchar *number)
{
    const gchar *digits;
    gsize len;

    if (!configured || !number || !g_str_equal (configured, number))
        return FALSE;

    digits = number[0] == '+' ? number + 1 : number;
    len = strlen (digits);
    return len >= 8 && len <= 15 && strspn (digits, "0123456789") == len;
}

static inline QmiMessage *
mm_salami_ims_dial_message (guint8       cid,
                           guint16      transaction,
                           const gchar *number,
                           GError     **error)
{
    const guint8  call_type = QMI_VOICE_CALL_TYPE_VOICE_IP;
    const guint64 audio = GUINT64_TO_LE (3); /* TX and RX */
    const guint64 video = 0;
    g_autoptr(QmiMessage) message = NULL;

    g_return_val_if_fail (mm_salami_ims_dial_matches (number, number), NULL);

    message = qmi_message_new (QMI_SERVICE_VOICE, cid, transaction, 0x0020);
    if (!qmi_message_add_raw_tlv (message, 0x01, (const guint8 *) number, strlen (number), error) ||
        !qmi_message_add_raw_tlv (message, 0x10, &call_type, sizeof (call_type), error) ||
        !qmi_message_add_raw_tlv (message, 0x18, (const guint8 *) &audio, sizeof (audio), error) ||
        !qmi_message_add_raw_tlv (message, 0x19, (const guint8 *) &video, sizeof (video), error))
        return NULL;

    return g_steal_pointer (&message);
}

static inline gboolean
mm_salami_ims_dial_read_call_id (QmiMessage *message,
                                guint8     *call_id,
                                GError    **error)
{
    const guint8 *field;
    guint16       length;
    guint16       result_le;
    guint16       error_le;

    field = qmi_message_get_raw_tlv (message, 0x02, &length);
    if (!field || length != 4) {
        g_set_error_literal (error, QMI_CORE_ERROR, QMI_CORE_ERROR_INVALID_MESSAGE, "Invalid Dial Call result");
        return FALSE;
    }

    memcpy (&result_le, field, sizeof (result_le));
    memcpy (&error_le, field + 2, sizeof (error_le));
    if (GUINT16_FROM_LE (result_le)) {
        const guint16 code = GUINT16_FROM_LE (error_le);

        g_set_error (error, QMI_PROTOCOL_ERROR, code, "IMS Dial Call returned QMI error %u", (guint) code);
        return FALSE;
    }

    field = qmi_message_get_raw_tlv (message, 0x10, &length);
    if (!field || length != 1 || field[0] == 0) {
        g_set_error_literal (error, QMI_CORE_ERROR, QMI_CORE_ERROR_INVALID_MESSAGE, "Invalid call index");
        return FALSE;
    }

    *call_id = field[0];
    return TRUE;
}

#endif
