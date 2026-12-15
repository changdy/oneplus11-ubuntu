// SPDX-License-Identifier: GPL-2.0-or-later
/* Included only by the private direct channel's HexagonFS implementation. */
#include <inttypes.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

enum { CONFIG = 1, INDEX, IRQ, DAE, CM, DEFAULTS, FRONT, REAR, READ_COUNT };
static const char *const ssc_read_tags[READ_COUNT] = {
    [CONFIG] = "vendor_config", [INDEX] = "registry_index", [IRQ] = "sns_irq",
    [DAE] = "dae", [CM] = "sns_cm", [DEFAULTS] = "default_sensors",
    [FRONT] = "alsps_platform.config", [REAR] = "cct_rear_platform.config",
};

/* Match complete names in the virtual namespace. Never retain a caller's
 * string or report configuration contents, identifiers or arbitrary paths. */
static unsigned ssc_read_tag(const char *name)
{
    static const char config[] = "/vendor/etc/sensors/sns_reg_config";
    static const char registry[] = "/persist/sensors/registry/registry/";
    if (!strcmp(name, config) || !strcmp(name, "/system/vendor/etc/sensors/sns_reg_config"))
        return CONFIG;
    if (!strncmp(name, "/mnt/vendor/", 12))
        name += 11;
    if (strncmp(name, registry, sizeof(registry) - 1))
        return 0;
    name += sizeof(registry) - 1;
    if (!strcmp(name, "sns_reg_config"))
        return INDEX;
    for (unsigned i = IRQ; i < READ_COUNT; ++i)
        if (!strcmp(name, ssc_read_tags[i]))
            return i;
    return 0;
}

static void ssc_first_read(unsigned tag)
{
    static atomic_bool seen[READ_COUNT];
    struct timespec now;
    if (!tag || tag >= READ_COUNT || !getenv("SALAMI_SSC_SURVEY") ||
        clock_gettime(CLOCK_BOOTTIME, &now) || atomic_exchange(&seen[tag], 1))
        return;
    fprintf(stderr, "SSC direct file_read %s boottime=%jd.%09ld s\n",
            ssc_read_tags[tag], (intmax_t)now.tv_sec, now.tv_nsec);
}
