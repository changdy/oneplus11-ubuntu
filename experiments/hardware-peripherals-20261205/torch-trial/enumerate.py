from ctypes import CDLL, POINTER, Structure, c_char_p, c_int, c_void_p
from pathlib import Path
import sys


class List(Structure):
    pass


List._fields_ = [('data', c_void_p), ('next', POINTER(List)), ('prev', POINTER(List))]
udev = CDLL('libgudev-1.0.so.0')
udev.g_udev_client_new.argtypes = (POINTER(c_char_p),)
udev.g_udev_client_new.restype = c_void_p
udev.g_udev_enumerator_new.argtypes = (c_void_p,)
udev.g_udev_enumerator_new.restype = c_void_p
for suffix in ('subsystem', 'name'):
    method = getattr(udev, 'g_udev_enumerator_add_match_' + suffix)
    method.argtypes = (c_void_p, c_char_p)
    method.restype = c_void_p
udev.g_udev_enumerator_execute.argtypes = (c_void_p,)
udev.g_udev_enumerator_execute.restype = POINTER(List)
udev.g_udev_device_get_name.argtypes = (c_void_p,)
udev.g_udev_device_get_name.restype = c_char_p
udev.g_udev_device_get_sysfs_attr_as_int.argtypes = (c_void_p, c_char_p)
udev.g_udev_device_get_sysfs_attr_as_int.restype = c_int

client = udev.g_udev_client_new((c_char_p * 2)(b'leds', None))
enumerator = udev.g_udev_enumerator_new(client)
udev.g_udev_enumerator_add_match_subsystem(enumerator, b'leds')
# These are the subsystem and both name filters in Phosh 0.54.0.
udev.g_udev_enumerator_add_match_name(enumerator, b'*:torch')
udev.g_udev_enumerator_add_match_name(enumerator, b'*:flash')
node = udev.g_udev_enumerator_execute(enumerator)
result = []
while node:
    device = node.contents.data
    name = udev.g_udev_device_get_name(device).decode()
    maximum = udev.g_udev_device_get_sysfs_attr_as_int(device, b'max_brightness')
    result.append((name, maximum))
    node = node.contents.next

assert Path('/sys/class/leds/white:flash-0').exists(), 'legacy name was not present in the fixture'
if sys.argv[1] == 'legacy':
    assert not result, result
    print('Phosh GUdev filters excluded white:flash-0')
else:
    maximum = 255 if sys.argv[1] == 'pmic' else 15
    assert result == [('white:flash', maximum)], result
    print(f'Phosh GUdev filters selected only white:flash, max brightness {maximum}')
