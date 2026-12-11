#include <gio/gio.h>
#include <net/if.h>

#include "mm-netlink.h"

typedef struct {
    GMainLoop *loop;
    guint pending;
} Check;

static void
get_address_ready (GObject *source, GAsyncResult *result, gpointer user_data)
{
    Check *check = user_data;
    g_autoptr(GError) error = NULL;
    g_autoptr(GByteArray) address = NULL;

    address = mm_netlink_get_hwaddr_finish (MM_NETLINK (source), result, &error);
    g_assert_no_error (error);
    g_assert_nonnull (address);
    g_assert_cmpuint (address->len, ==, 6);
    if (--check->pending == 0)
        g_main_loop_quit (check->loop);
}

int
main (void)
{
    const guint count = 24;
    const guint ifindex = if_nametoindex ("lo");
    MMNetlink *netlink = mm_netlink_get ();
    g_autoptr(GMainLoop) loop = g_main_loop_new (NULL, FALSE);
    Check check = { .loop = loop, .pending = count };

    g_assert_cmpuint (ifindex, >, 0);
    for (guint i = 0; i < count; i++)
        mm_netlink_get_hwaddr (netlink, ifindex, NULL, get_address_ready, &check);
    g_main_loop_run (loop);
    g_print ("%u ordinary RTM_GETLINK lookups completed with the repaired object\n", count);
    return 0;
}
