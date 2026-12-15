#!/usr/bin/env python3
"""Exercise the packaged Phosh widget in the disposable QEMU guest only."""
import subprocess
import time
from pathlib import Path

import gi

gi.require_version("Gtk", "3.0")
from gi.repository import Gio, GLib, GObject, Gtk

assert Path("/sys/module/simulated_battery/parameters/soc").exists()
threshold = Path("/sys/class/power_supply/qcom-battmgr-bat/charge_control_end_threshold")
plugin = "salami-charge-limit"
assert Gio.Settings.new("sm.puri.phosh.plugins").get_strv("quick-settings").count(plugin) == 1
point = Gio.IOExtensionPoint.register("phosh-quick-setting-widget")
point.set_required_type(Gtk.Widget)
Gio.io_modules_scan_all_in_directory("/usr/lib/aarch64-linux-gnu/phosh/plugins")
extension = point.get_extension_by_name(plugin)
assert extension
tile = GObject.new(extension.get_type(), can_show_status=True)
button = tile.get_children()[0]


def wait_for(condition):
    deadline = time.monotonic() + 15
    context = GLib.MainContext.default()
    while time.monotonic() < deadline:
        context.iteration(False)
        if condition():
            return
        time.sleep(0.02)
    raise AssertionError((tile.props.status_icon.props.info, tile.props.active, tile.get_sensitive()))


def check(active):
    wait_for(lambda: tile.get_sensitive() and tile.props.active == active)
    info = tile.props.status_icon.props.info
    print("CHARGE_TILE", info, tile.props.active, tile.get_sensitive())
    assert tile.get_visible() and tile.get_sensitive() and tile.props.active == active
    assert info == ("限充 80%" if active else "限充已关")
    assert threshold.read_text().strip() == ("80" if active else "100")


check(True)
assert tile.props.long_press_action_name == "panel.launch-panel"
tile.props.can_show_status = False
assert not tile.get_sensitive()
button.clicked()
tile.props.can_show_status = True
button.clicked()
assert not tile.get_sensitive()
button.clicked()
check(False)
button.clicked()
check(True)
subprocess.run(["busctl", "call", "org.freedesktop.UPower",
                "/org/freedesktop/UPower/devices/battery_qcom_battmgr_bat",
                "org.freedesktop.UPower.Device", "EnableChargeThreshold", "b", "false"], check=True)
check(False)
subprocess.run(["systemctl", "stop", "upower.service"], check=True)
wait_for(lambda: not tile.get_sensitive())
assert tile.props.status_icon.props.info == "限充不可用"
subprocess.run(["systemctl", "start", "upower.service"], check=True)
check(False)
button.clicked()
check(True)
subprocess.run(["rmmod", "simulated_battery"], check=True)
wait_for(lambda: not tile.get_sensitive())
subprocess.run(["insmod", "./simulated_battery.ko"], check=True)
check(True)
button.clicked()
check(False)
tile.destroy()
print("CHARGE_TILE_PASS")
