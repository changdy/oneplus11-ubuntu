// SPDX-License-Identifier: GPL-3.0-or-later
// Phosh quick setting for the PHB110's UPower-managed battery.
#include <phosh/phosh-plugin.h>
#include <libphosh-0.45/quick-setting.h>

#define PLUGIN "salami-charge-limit"
#define EXTENSION PHOSH_PLUGIN_EXTENSION_POINT_QUICK_SETTING_WIDGET
#define UPOWER "org.freedesktop.UPower"
#define BATTERY "/org/freedesktop/UPower/devices/battery_qcom_battmgr_bat"

G_DECLARE_FINAL_TYPE (SalamiChargeLimit, salami_charge_limit, SALAMI, CHARGE_LIMIT, PhoshQuickSetting)

struct _SalamiChargeLimit {
    PhoshQuickSetting parent;
    PhoshStatusIcon *icon;
    GDBusProxy *battery;
    guint devices;
    gboolean pending;
    guint failure;
};

G_DEFINE_TYPE (SalamiChargeLimit, salami_charge_limit, PHOSH_TYPE_QUICK_SETTING)

static void connect_battery (SalamiChargeLimit *self);

static void
update (SalamiChargeLimit *self)
{
    g_autoptr (GVariant) supported = NULL, enabled = NULL, end = NULL;
    gboolean available, active;
    const char *label;

    if (!self->icon)
        return;
    if (self->battery) {
        supported = g_dbus_proxy_get_cached_property (self->battery, "ChargeThresholdSupported");
        enabled = g_dbus_proxy_get_cached_property (self->battery, "ChargeThresholdEnabled");
        end = g_dbus_proxy_get_cached_property (self->battery, "ChargeEndThreshold");
    }
    available = supported && g_variant_get_boolean (supported) && enabled &&
                end && g_variant_get_uint32 (end) == 80;
    active = available && g_variant_get_boolean (enabled);
    label = active ? "限充 80%" : "限充已关";
    if (!available)
        label = "限充不可用";
    else if (self->failure)
        label = "切换失败";

    phosh_status_icon_set_icon_name (self->icon, active ? "battery-level-80-symbolic" :
                                                         "battery-level-100-symbolic");
    phosh_status_icon_set_info (self->icon, label);
    phosh_quick_setting_set_active (PHOSH_QUICK_SETTING (self), active);
    /* Phosh binds can-show-status to the inverse of the shell's locked state. */
    gtk_widget_set_sensitive (GTK_WIDGET (self), available && !self->pending &&
        phosh_quick_setting_get_can_show_status (PHOSH_QUICK_SETTING (self)));
}

static gboolean
clear_failure (gpointer data)
{
    SalamiChargeLimit *self = data;
    self->failure = 0;
    update (self);
    return G_SOURCE_REMOVE;
}

static void
toggle_done (GObject *source, GAsyncResult *result, gpointer data)
{
    g_autoptr (SalamiChargeLimit) self = data;
    g_autoptr (GError) error = NULL;
    g_autoptr (GVariant) reply = g_dbus_proxy_call_finish (G_DBUS_PROXY (source), result, &error);

    if (!self->icon)
        return;
    self->pending = FALSE;
    if (!reply) {
        g_warning ("Could not toggle charge limit: %s", error->message);
        self->failure = g_timeout_add_seconds (3, clear_failure, self);
    }
    update (self);
}

static void
toggle (SalamiChargeLimit *self)
{
    if (self->pending || !self->battery || !gtk_widget_is_sensitive (GTK_WIDGET (self)))
        return;
    g_clear_handle_id (&self->failure, g_source_remove);
    self->pending = TRUE;
    update (self);
    g_dbus_proxy_call (self->battery, "EnableChargeThreshold",
        g_variant_new ("(b)", !phosh_quick_setting_get_active (PHOSH_QUICK_SETTING (self))),
        G_DBUS_CALL_FLAGS_NONE, 10000, NULL, toggle_done, g_object_ref (self));
}

/* A battery that appears after the shell has started needs a fresh GetAll.
 * Service restarts themselves are already handled by GDBusProxy. */
static void
device_changed (GDBusConnection *bus, const char *sender, const char *path,
                const char *interface, const char *signal, GVariant *parameters, gpointer data)
{
    SalamiChargeLimit *self = data;
    const char *device;

    if (!g_variant_is_of_type (parameters, G_VARIANT_TYPE ("(o)")))
        return;
    g_variant_get (parameters, "(&o)", &device);
    if (!g_str_equal (device, BATTERY))
        return;
    if (g_str_equal (signal, "DeviceAdded")) {
        connect_battery (self);
    } else if (g_str_equal (signal, "DeviceRemoved")) {
        g_dbus_proxy_set_cached_property (self->battery, "ChargeThresholdSupported", NULL);
        update (self);
    }
}

static void
battery_ready (GObject *source, GAsyncResult *result, gpointer data)
{
    g_autoptr (SalamiChargeLimit) self = data;
    g_autoptr (GError) error = NULL;
    g_autoptr (GDBusProxy) proxy = g_dbus_proxy_new_for_bus_finish (result, &error);

    if (!proxy) {
        g_warning ("Could not connect to UPower: %s", error->message);
        return;
    }
    if (!self->icon)
        return;
    if (!self->devices)
        self->devices = g_dbus_connection_signal_subscribe (g_dbus_proxy_get_connection (proxy),
            UPOWER, UPOWER, NULL, "/org/freedesktop/UPower", NULL, G_DBUS_SIGNAL_FLAGS_NONE,
            device_changed, self, NULL);
    g_set_object (&self->battery, proxy);
    g_signal_connect_object (proxy, "g-properties-changed", G_CALLBACK (update), self, G_CONNECT_SWAPPED);
    g_signal_connect_object (proxy, "notify::g-name-owner", G_CALLBACK (update), self, G_CONNECT_SWAPPED);
    update (self);
}

static void
connect_battery (SalamiChargeLimit *self)
{
    g_dbus_proxy_new_for_bus (G_BUS_TYPE_SYSTEM, G_DBUS_PROXY_FLAGS_DO_NOT_AUTO_START, NULL,
        UPOWER, BATTERY, UPOWER ".Device", NULL, battery_ready, g_object_ref (self));
}

static void
salami_charge_limit_init (SalamiChargeLimit *self)
{
    self->icon = g_object_new (PHOSH_TYPE_STATUS_ICON, "visible", TRUE, "pixel-size", 16, NULL);
    g_object_set (self, "status-icon", self->icon,
                  "long-press-action-name", "panel.launch-panel",
                  "long-press-action-target", "('power', [<''>])", NULL);
    g_signal_connect (self, "clicked", G_CALLBACK (toggle), NULL);
    g_signal_connect (self, "notify::can-show-status", G_CALLBACK (update), NULL);
    update (self);
    connect_battery (self);
}

static void
salami_charge_limit_dispose (GObject *object)
{
    SalamiChargeLimit *self = SALAMI_CHARGE_LIMIT (object);
    self->icon = NULL;
    g_clear_handle_id (&self->failure, g_source_remove);
    if (self->devices) {
        g_dbus_connection_signal_unsubscribe (g_dbus_proxy_get_connection (self->battery), self->devices);
        self->devices = 0;
    }
    g_clear_object (&self->battery);
    G_OBJECT_CLASS (salami_charge_limit_parent_class)->dispose (object);
}

static void
salami_charge_limit_class_init (SalamiChargeLimitClass *klass)
{
    G_OBJECT_CLASS (klass)->dispose = salami_charge_limit_dispose;
}

void
g_io_module_load (GIOModule *module)
{
    g_type_module_use (G_TYPE_MODULE (module));
    g_io_extension_point_implement (EXTENSION, salami_charge_limit_get_type (), PLUGIN, 10);
}

void
g_io_module_unload (GIOModule *module)
{
}

char **
g_io_phosh_plugin_salami_charge_limit_query (void)
{
    char *points[] = {EXTENSION, NULL};
    return g_strdupv (points);
}
