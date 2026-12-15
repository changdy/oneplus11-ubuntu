// SPDX-License-Identifier: GPL-3.0-or-later
/* Subscribe to both PHB110 light sensors on an already running SSC service.
 * Build with libssc 0.4.4. No registry, display or LED writes.
 */
#define _POSIX_C_SOURCE 200809L
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include <libssc-sensor-light.h>

typedef struct {
    const char *type;
    SSCSensorLight *device;
    guint64 hi, lo;
    unsigned count;
    gboolean ready, opened;
} Source;

static void measurement(SSCSensorLight *device, gfloat lux, gpointer data)
{
    Source *s = data;
    struct timespec t;

    if (device != s->device || !s->opened || !isfinite(lux) || lux < 0)
        return;
    /* libssc delivers lux without the SSC event timestamp. */
    if (clock_gettime(CLOCK_MONOTONIC, &t))
        return;
    printf("SAMPLE %s %lld%09ld %.9g\n", s->type,
           (long long)t.tv_sec, t.tv_nsec, (double)lux);
    s->count++;
}

static void created(GObject *object, GAsyncResult *res, gpointer data)
{
    Source *s = data;
    (void)object;
    s->device = ssc_sensor_light_new_finish(res, NULL);
    s->ready = TRUE;
}

static gboolean discover(Source *s)
{
    /* The convenience constructor hardcodes ambient_light. Set the
     * construct-only data type before libssc resolves the sensor UID. */
    g_async_initable_new_async(SSC_TYPE_SENSOR_LIGHT, G_PRIORITY_DEFAULT,
                               NULL, created, s, SSC_SENSOR_DATA_TYPE, s->type, NULL);
    while (!s->ready)
        g_main_context_iteration(NULL, TRUE);
    if (!s->device)
        return FALSE;

    g_autofree char *actual = NULL;
    g_object_get(s->device, SSC_SENSOR_DATA_TYPE, &actual,
                 SSC_SENSOR_UID_HIGH, &s->hi, SSC_SENSOR_UID_LOW, &s->lo, NULL);
    return !g_strcmp0(actual, s->type) && (s->hi || s->lo);
}

static gboolean stop_loop(gpointer loop)
{
    g_main_loop_quit(loop);
    return G_SOURCE_REMOVE;
}

static int check_api(void)
{
    GObjectClass *klass = g_type_class_ref(SSC_TYPE_SENSOR_LIGHT);
    GParamSpec *p = g_object_class_find_property(klass, SSC_SENSOR_DATA_TYPE);
    gboolean ok = p && (p->flags & G_PARAM_CONSTRUCT_ONLY) &&
                  p->value_type == G_TYPE_STRING &&
                  g_signal_lookup("measurement", SSC_TYPE_SENSOR_LIGHT);
    g_type_class_unref(klass);
    if (!ok)
        return 3;
    puts("libssc light class supports typed construction and measurements");
    return 0;
}

int main(int argc, char **argv)
{
    Source pair[] = {{.type = "ambient_light_rear"}, {.type = "ambient_light"}};
    char *end;
    int rc = 0;

    if (argc == 2 && !strcmp(argv[1], "--check"))
        return check_api();
    if (argc != 2 || !*argv[1] || strspn(argv[1], "0123456789") != strlen(argv[1])) {
        fprintf(stderr, "Usage: %s --check | SECONDS (2..60)\n", argv[0]);
        return 2;
    }
    long seconds = strtol(argv[1], &end, 10);
    if (*end || seconds < 2 || seconds > 60)
        return 2;

    setbuf(stdout, NULL);
    alarm(seconds + 18); /* Bound synchronous setup and teardown too. */
    g_autoptr(GMainLoop) loop = g_main_loop_new(NULL, FALSE);
    for (size_t i = 0; i < G_N_ELEMENTS(pair); i++) {
        if (!discover(&pair[i])) {
            fprintf(stderr, "Discovery failed for %s\n", pair[i].type);
            rc = 3;
            goto out;
        }
    }
    if (pair[0].hi == pair[1].hi && pair[0].lo == pair[1].lo) {
        fprintf(stderr, "Both types resolved to the same light sensor\n");
        rc = 4;
        goto out;
    }
    for (size_t i = 0; i < G_N_ELEMENTS(pair); i++) {
        Source *s = &pair[i];
        g_signal_connect(s->device, "measurement", G_CALLBACK(measurement), s);
        if (!ssc_sensor_light_open_sync(s->device, NULL, NULL)) {
            fprintf(stderr, "Open failed for %s\n", s->type);
            rc = 5;
            goto out;
        }
        s->opened = TRUE;
    }
    puts("READY distinct ambient_light_rear ambient_light");
    g_timeout_add(seconds * 1000, stop_loop, loop);
    g_main_loop_run(loop);

out:
    for (size_t i = G_N_ELEMENTS(pair); i > 0; i--) {
        Source *s = &pair[i - 1];
        if (s->opened) {
            s->opened = FALSE;
            if (!ssc_sensor_light_close_sync(s->device, NULL, NULL) && !rc)
                rc = 6;
            printf("END %s %u\n", s->type, s->count);
            if (!s->count && !rc)
                rc = 7;
        }
        g_clear_object(&s->device);
    }
    return rc;
}
