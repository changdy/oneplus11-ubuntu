"""Apply the isolated PHB110 dial trial to the verified Ubuntu source tree."""

import difflib
from pathlib import Path
import sys


root = Path(sys.argv[1])
patch_path = Path(sys.argv[2])
header = Path(__file__).with_name('mm-salami-ims-dial.h')
source = root / 'src/mm-call-qmi.c'
old = source.read_text()


def replace_once(text, old_text, new_text):
    if text.count(old_text) != 1:
        raise ValueError(f'Unexpected ModemManager source around {old_text[:65]!r}')
    return text.replace(old_text, new_text, 1)


new = replace_once(old, '#include "mm-call-qmi.h"\n',
                   '#include "mm-call-qmi.h"\n#include "mm-salami-ims-dial.h"\n')
new = replace_once(new, '    MMBaseModem *modem = NULL;\n', '')
new = replace_once(new, '    g_object_unref (modem);\n', '')
new = replace_once(new, '''static void
call_start (MMBaseCall          *self,''', '''static void
salami_ims_dial_ready (QmiDevice    *device,
                       GAsyncResult *res,
                       GTask        *task)
{
    g_autoptr(QmiMessage) output = NULL;
    GError              *error = NULL;
    guint8               call_id;

    output = qmi_device_command_full_finish (device, res, &error);
    if (!output || !mm_salami_ims_dial_read_call_id (output, &call_id, &error)) {
        g_task_return_error (task, error);
    } else {
        mm_base_call_set_index (MM_BASE_CALL (g_task_get_source_object (task)), call_id);
        g_task_return_boolean (task, TRUE);
    }
    g_object_unref (task);
}

static void
salami_ims_dial_start (QmiClient   *client,
                      const gchar *number,
                      GTask       *task)
{
    g_autofree gchar    *compatible = NULL;
    g_autoptr(QmiMessage) message = NULL;
    GError              *error = NULL;

    if (!mm_salami_ims_dial_matches (number, number) ||
        !g_file_get_contents ("/sys/firmware/devicetree/base/compatible", &compatible, NULL, NULL) ||
        !g_str_equal (compatible, "oneplus,salami")) {
        g_task_return_new_error (task, MM_CORE_ERROR, MM_CORE_ERROR_INVALID_ARGS,
                                 "The IMS dial trial requires Salami and an ordinary test number");
        g_object_unref (task);
        return;
    }

    message = mm_salami_ims_dial_message (qmi_client_get_cid (client),
                                          qmi_client_get_next_transaction_id (client),
                                          number, &error);
    if (!message) {
        g_task_return_error (task, error);
        g_object_unref (task);
        return;
    }

    mm_obj_dbg (g_task_get_source_object (task), "starting the selected IMS dial trial");
    qmi_device_command_full (QMI_DEVICE (qmi_client_peek_device (client)), message, NULL, 90, NULL,
                             (GAsyncReadyCallback) salami_ims_dial_ready, task);
}

static void
call_start (MMBaseCall          *self,''')
new = replace_once(new, '''    QmiMessageVoiceDialCallInput *input;

    /* Ensure Voice client */''', '''    QmiMessageVoiceDialCallInput *input;
    const gchar                  *number;
    const gchar                  *trial_number;

    /* Ensure Voice client */''')
new = replace_once(new, '''    input = qmi_message_voice_dial_call_input_new ();
    qmi_message_voice_dial_call_input_set_calling_number (
        input,
        mm_gdbus_call_get_number (MM_GDBUS_CALL (self)),
        NULL);''', '''    number = mm_gdbus_call_get_number (MM_GDBUS_CALL (self));
    trial_number = g_getenv ("MM_SALAMI_IMS_DIAL_NUMBER");
    if (trial_number && g_strcmp0 (trial_number, number) == 0) {
        salami_ims_dial_start (client, number, task);
        return;
    }

    input = qmi_message_voice_dial_call_input_new ();
    qmi_message_voice_dial_call_input_set_calling_number (input, number, NULL);''')

header_text = header.read_text()
patch = ''.join(difflib.unified_diff(old.splitlines(True), new.splitlines(True),
                                    'a/src/mm-call-qmi.c', 'b/src/mm-call-qmi.c'))
patch += ''.join(difflib.unified_diff([], header_text.splitlines(True),
                                     '/dev/null', 'b/src/mm-salami-ims-dial.h'))
patch_path.write_text(patch)
source.write_text(new)
header_target = root / 'src/mm-salami-ims-dial.h'
with header_target.open('x') as target:
    target.write(header_text)
