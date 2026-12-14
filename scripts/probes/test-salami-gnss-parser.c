/* Feed synthetic Salami reports through the ARM64 libmm-glib and GeoClue parsers. */
#include <stdio.h>
#include "gclue-location.h"

typedef struct _MMLocationGpsNmea MMLocationGpsNmea;
typedef struct _MMLocationGpsRaw MMLocationGpsRaw;
MMLocationGpsNmea *mm_location_gps_nmea_new (void);
MMLocationGpsRaw *mm_location_gps_raw_new (void);
gboolean mm_location_gps_nmea_add_trace (MMLocationGpsNmea *, const gchar *);
gboolean mm_location_gps_raw_add_trace (MMLocationGpsRaw *, const gchar *);
const gchar *mm_location_gps_nmea_get_trace (MMLocationGpsNmea *, const gchar *);
GVariant *mm_location_gps_raw_get_dictionary (MMLocationGpsRaw *);

int main (void)
{
    MMLocationGpsNmea *nmea = mm_location_gps_nmea_new ();
    MMLocationGpsRaw *raw = mm_location_gps_raw_new ();

    for (int i = 0; i < 3; i++) {
        char line[256];
        const char *sentences[3];
        g_autoptr(GVariant) dict = NULL;
        GClueLocation *location;

        for (int j = 0; j < 2; j++) {
            g_assert_nonnull (fgets (line, sizeof line, stdin));
            g_strchomp (line);
            g_assert_true (mm_location_gps_nmea_add_trace (nmea, line));
            mm_location_gps_raw_add_trace (raw, line);
        }
        /* GeoClue 2.7.2 src/gclue-modem-manager.c looks up these exact keys. */
        sentences[0] = mm_location_gps_nmea_get_trace (nmea, "$GPGGA");
        sentences[1] = mm_location_gps_nmea_get_trace (nmea, "$GPRMC");
        sentences[2] = NULL;
        g_assert_nonnull (sentences[0]);
        g_assert_nonnull (sentences[1]);
        location = gclue_location_create_from_nmeas (sentences, NULL);
        dict = mm_location_gps_raw_get_dictionary (raw);
        if (i == 1) {
            double lat, lon;
            g_assert_nonnull (location);
            g_assert_nonnull (dict);
            g_assert_true (g_variant_lookup (dict, "latitude", "d", &lat));
            g_assert_true (g_variant_lookup (dict, "longitude", "d", &lon));
            g_assert_cmpfloat_with_epsilon (lat, -12.5, 1e-7);
            g_assert_cmpfloat_with_epsilon (lon, 34.75, 1e-7);
            g_assert_cmpfloat_with_epsilon (gclue_location_get_latitude (location), lat, 1e-7);
            g_assert_cmpfloat_with_epsilon (gclue_location_get_longitude (location), lon, 1e-7);
            g_object_unref (location);
        } else {
            g_assert_null (location);
            g_assert_null (dict);
        }
    }
    g_object_unref (raw);
    g_object_unref (nmea);
    puts ("PASS ARM64 ModemManager and GeoClue: no fix, synthetic fix, fix lost");
    return 0;
}
