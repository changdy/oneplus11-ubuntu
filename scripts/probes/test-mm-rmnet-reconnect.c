/* Exercise the packaged daemon's SETLINK callbacks in a new, isolated netns. */
#define _GNU_SOURCE
#include <errno.h>
#include <net/if.h>
#include <sched.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>

#include "mm-netlink.h"

static void
ip (const char *command)
{
    g_autoptr(GError) error = NULL;
    gint status;

    g_spawn_command_line_sync (command, NULL, NULL, &status, &error);
    g_assert_no_error (error);
    g_spawn_check_wait_status (status, &error);
    g_assert_no_error (error);
}

static void
ready (GObject *source, GAsyncResult *result, gpointer data)
{
    GAsyncResult **reply = data;
    g_assert_null (*reply);
    *reply = g_object_ref (result);
}

static void
set_link (MMNetlink *netlink, guint index, gboolean up, guint mtu, gboolean deleted)
{
    g_autoptr(GAsyncResult) result = NULL;
    g_autoptr(GError) error = NULL;
    gboolean success;

    mm_netlink_setlink (netlink, index, up, mtu, NULL, ready, &result);
    while (!result)
        g_main_context_iteration (NULL, TRUE);
    success = mm_netlink_setlink_finish (netlink, result, &error);
    if (deleted) {
        g_assert_false (success);
        /* 1.25.95 passes nlmsgerr.error (negative) directly to GIO. Check
         * this build's actual callback, rejecting timeouts and send errors. */
        g_assert_error (error, G_IO_ERROR, (gint) g_io_error_from_errno (-ENODEV));
        g_assert_true (g_str_has_prefix (error->message, "Netlink message with transaction "));
    } else {
        g_assert_no_error (error);
        g_assert_true (success);
    }
}

static void
verify_link (int fd, gboolean up, int mtu)
{
    struct ifreq link = { .ifr_name = "qmapmux0.0" };
    g_assert_cmpint (ioctl (fd, SIOCGIFFLAGS, &link), ==, 0);
    g_assert_cmpint (!!(link.ifr_flags & IFF_UP), ==, up);
    g_assert_cmpint (ioctl (fd, SIOCGIFMTU, &link), ==, 0);
    g_assert_cmpint (link.ifr_mtu, ==, mtu);
}

int
main (void)
{
    const guint rounds = 32;
    guint previous = 0;
    MMNetlink *netlink;
    int fd;

    /* Never touch the host's or the guest's existing interfaces. */
    if (unshare (CLONE_NEWNET) != 0)
        g_error ("Cannot isolate RMNET test: %s", g_strerror (errno));
    ip ("/usr/bin/ip link add mmtest0 type veth peer name mmtest1");
    ip ("/usr/bin/ip link set mmtest0 up");
    ip ("/usr/bin/ip link set mmtest1 up");
    fd = socket (AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    g_assert_cmpint (fd, >=, 0);
    netlink = mm_netlink_get ();
    for (guint i = 0; i < rounds; ++i) {
        guint index;
        guint mtu = (i % 2) ? 1400 : 1420;

        ip ("/usr/bin/ip link add link mmtest0 name qmapmux0.0 type rmnet mux_id 1");
        index = if_nametoindex ("qmapmux0.0");
        g_assert_cmpuint (index, >, previous);
        set_link (netlink, index, TRUE, mtu, FALSE);
        verify_link (fd, TRUE, mtu);
        set_link (netlink, index, FALSE, 0, FALSE);
        verify_link (fd, FALSE, mtu);
        ip ("/usr/bin/ip link delete qmapmux0.0");
        g_assert_cmpuint (if_nametoindex ("qmapmux0.0"), ==, 0);
        set_link (netlink, index, TRUE, 0, TRUE);
        previous = index;
    }
    close (fd);
    g_print ("MM_RMNET_PASS cycles=%u SETLINK=%u deleted-link errors=%u\n",
             rounds, rounds * 2, rounds);
    return 0;
}
