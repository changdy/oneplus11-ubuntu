/* Check the paths and metadata seen by the DSP, including duplicate names. */
#include "hexagonfs.h"
#include "rpcd_builder.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>

int main(int argc, char **argv)
{
    struct hexagonfs_fd *fds[HEXAGONFS_MAX_FD] = {0};
    const struct {
        const char *path, *content;
        time_t mtime;
    } cases[] = {
        {"/vendor/etc/sensors/config/qsh_ble.json", "vendor", 1750315881},
        {"/system/vendor/etc/sensors/config/qsh_ble.json", "vendor", 1750315881},
        {"/odm/etc/sensor/config/qsh_ble.json", "odm", 1750319091},
        {"/vendor/etc/sensors/sns_reg_config",
         "file=input=json.lst\nfile=config=/odm/etc/sensor/config\n", 0},
        {"/vendor/etc/sensors/config/json.lst", "qsh_ble.json\n", 0},
    };
    assert(argc == 2);
    int root = hexagonfs_open_root(fds, construct_root_dir(argv[1], "adsp"));
    assert(root >= 0);
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i) {
        struct stat st;
        char buf[128];
        size_t len = strlen(cases[i].content);
        int fd = hexagonfs_openat(fds, root, root, cases[i].path);
        assert(fd >= 0);
        assert(!hexagonfs_fstat(fds, fd, &st));
        assert(!cases[i].mtime || st.st_mtime == cases[i].mtime);
        assert(hexagonfs_read(fds, fd, sizeof(buf), buf) == (ssize_t)len);
        assert(!memcmp(buf, cases[i].content, len));
        hexagonfs_close(fds, fd);
    }
#ifdef TEST_SSC_READS
    const char *groups[] = {"sns_reg_config", "sns_irq", "dae", "sns_cm", "default_sensors",
                            "alsps_platform.config", "cct_rear_platform.config", "unknown"};
    for (size_t i = 0; i < sizeof(groups) / sizeof(groups[0]); ++i) {
        char name[160], buf[16];
        for (int alias = 0; alias < 2; alias++) {
            snprintf(name, sizeof(name), "%s/persist/sensors/registry/registry/%s",
                     alias ? "" : "/mnt/vendor", groups[i]);
            int fd = hexagonfs_openat(fds, root, root, name);
            assert(fd >= 0 && fds[fd]->ssc_read_tag == (i == 7 ? 0 : i + 2));
            assert(hexagonfs_read(fds, fd, 0, buf) == 0);
            assert(hexagonfs_read(fds, fd, 2, buf) == 2);
            assert(hexagonfs_read(fds, fd, sizeof(buf), buf) == 5);
            assert(hexagonfs_read(fds, fd, sizeof(buf), buf) == 0);
            assert(!hexagonfs_close(fds, fd));
        }
    }
#endif
    hexagonfs_close(fds, root);
    puts("HexagonFS separate vendor and ODM paths and timestamps passed");
    return 0;
}
