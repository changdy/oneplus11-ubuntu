from pathlib import Path
import difflib
src=Path('phb110-mm-reconnect-20261214-v2/source/src/mm-shared-qmi.c')
old=src.read_text()
s=old
def insert(before, text):
    global s
    assert s.count(before)==1,before
    s=s.replace(before,text+before)
insert('    QmiClient                      *loc_client;', '''    gboolean                        salami_gnss;
    GSubprocess                    *salami_child;
''')
insert('    if (priv->loc_location_nmea_indication_id)\n', '''    if (priv->salami_child) {
        g_output_stream_close (g_subprocess_get_stdin_pipe (priv->salami_child), NULL, NULL);
        g_clear_object (&priv->salami_child);
    }
''')
insert('static Private *\nget_private',r'''/* PHB110 ships AP-generated NMEA. The independent LOC session is opened
 * on request, after MM's normal location authorization and source checks. */
#define SALAMI_GNSS "/usr/lib/salami/gnss"

static gboolean
uses_salami_gnss (MMSharedQmi *self)
{
    g_autofree gchar *compatible = NULL;
    gsize len;

    return g_strcmp0 (mm_base_modem_get_plugin (MM_BASE_MODEM (self)), "qcom-soc") == 0 &&
           g_file_test (SALAMI_GNSS, G_FILE_TEST_IS_EXECUTABLE) &&
           g_file_get_contents ("/proc/device-tree/compatible", &compatible, &len, NULL) &&
           len >= sizeof ("oneplus,salami") &&
           memcmp (compatible, "oneplus,salami", sizeof ("oneplus,salami")) == 0;
}

''')
insert('        priv->config_active_i = -1;\n\n        /* Setup parent class', '''        priv->salami_gnss = uses_salami_gnss (self);
''')
insert('static void\nstop_gps_engine (',r'''typedef struct {
    GWeakRef          owner;
    GSubprocess      *child;
    GTask            *starting;
    GDataInputStream *input;
} SalamiReader;

static void
salami_read_ready (GDataInputStream *input, GAsyncResult *res, SalamiReader *reader)
{
    g_autoptr(GObject) owner = g_weak_ref_get (&reader->owner);
    Private *priv = owner ? get_private (MM_SHARED_QMI (owner)) : NULL;
    g_autofree gchar *line = g_data_input_stream_read_line_finish (input, res, NULL, NULL);

    if (!line || !priv || priv->salami_child != reader->child ||
        (reader->starting && !g_str_equal (line, "READY"))) {
        if (priv && priv->salami_child == reader->child) {
            mm_obj_warn (MM_SHARED_QMI (owner), "Salami GNSS session terminated unexpectedly");
            g_output_stream_close (g_subprocess_get_stdin_pipe (reader->child), NULL, NULL);
            g_clear_object (&priv->salami_child);
        }
        if (reader->starting) {
            g_task_return_new_error (reader->starting, MM_CORE_ERROR, MM_CORE_ERROR_FAILED,
                                     "Could not start the Salami GNSS session");
            g_object_unref (reader->starting);
        }
        g_weak_ref_clear (&reader->owner);
        g_object_unref (reader->child);
        g_object_unref (reader->input);
        g_free (reader);
        return;
    }

    if (reader->starting) {
        g_task_return_boolean (reader->starting, TRUE);
        g_clear_object (&reader->starting);
    } else if (g_str_has_prefix (line, "$GNGGA,") || g_str_has_prefix (line, "$GNRMC,"))
        mm_iface_modem_location_gps_update (MM_IFACE_MODEM_LOCATION (owner), line);

    g_data_input_stream_read_line_async (input, G_PRIORITY_DEFAULT, NULL,
                                         (GAsyncReadyCallback)salami_read_ready, reader);
}

static void
salami_start (MMSharedQmi *self, GTask *task)
{
    Private *priv = get_private (self);
    GError *error = NULL;
    SalamiReader *reader;

    if (priv->salami_child) {
        g_task_return_new_error (task, MM_CORE_ERROR, MM_CORE_ERROR_IN_PROGRESS, "GNSS already starting");
        g_object_unref (task);
        return;
    }
    priv->salami_child = g_subprocess_new (G_SUBPROCESS_FLAGS_STDIN_PIPE | G_SUBPROCESS_FLAGS_STDOUT_PIPE,
                                           &error, SALAMI_GNSS, "--mm", NULL);
    if (!priv->salami_child) {
        g_task_return_error (task, error);
        g_object_unref (task);
        return;
    }
    reader = g_new0 (SalamiReader, 1);
    g_weak_ref_init (&reader->owner, self);
    reader->child = g_object_ref (priv->salami_child);
    reader->starting = task;
    reader->input = g_data_input_stream_new (g_subprocess_get_stdout_pipe (reader->child));
    g_data_input_stream_read_line_async (reader->input, G_PRIORITY_DEFAULT, NULL,
                                         (GAsyncReadyCallback)salami_read_ready, reader);
}

static void
salami_stop_ready (GSubprocess *child, GAsyncResult *res, GTask *task)
{
    GError *error = NULL;

    if (!g_subprocess_wait_check_finish (child, res, &error))
        g_task_return_error (task, error);
    else
        g_task_return_boolean (task, TRUE);
    g_object_unref (task);
}

''')
idx=s.index('static void\nstop_gps_engine (')
i=s.index('    if (priv->pds_client) {',idx)
s=s[:i]+'''    if (priv->salami_gnss) {
        g_autoptr(GSubprocess) child = g_steal_pointer (&priv->salami_child);

        if (child) {
            g_output_stream_close (g_subprocess_get_stdin_pipe (child), NULL, NULL);
            g_subprocess_wait_check_async (child, NULL, (GAsyncReadyCallback)salami_stop_ready, task);
        } else {
            g_task_return_boolean (task, TRUE);
            g_object_unref (task);
        }
        return;
    }

'''+s[i:]
insert('        setup_required_nmea_traces (self,', '''        if (priv->salami_gnss) {
            salami_start (self, g_task_new (self, NULL, (GAsyncReadyCallback)start_gps_engine_ready, task));
            return;
        }
''')
insert('    /* If we have support for the PDS or LOC client, GPS and A-GPS location is supported */', '''    if (priv->salami_gnss) {
        g_task_return_int (task, sources | MM_MODEM_LOCATION_SOURCE_GPS_NMEA | MM_MODEM_LOCATION_SOURCE_GPS_RAW);
        g_object_unref (task);
        return;
    }

''')
insert('    unlock_location_engine (self, task);', '''    if (priv->salami_gnss) {
        location_load_capabilities (self, task);
        return;
    }
''')
insert('    /* If no LOC client, no assistance data right away */', '''    /* The .831 firmware uses QueryXtraInfo, not GetPredictedOrbitsDataSource. */
    if (get_private (MM_SHARED_QMI (self))->salami_gnss) {
        g_task_return_int (task, MM_MODEM_LOCATION_ASSISTANCE_DATA_TYPE_NONE);
        g_object_unref (task);
        return;
    }

''')
print(''.join(difflib.unified_diff(old.splitlines(True),s.splitlines(True),'a/src/mm-shared-qmi.c','b/src/mm-shared-qmi.c')),end='')
