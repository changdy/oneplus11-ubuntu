// SPDX-License-Identifier: GPL-2.0-only
#include <dt-bindings/leds/common.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/property.h>
#include <linux/regmap.h>

#define FLASH_BASE 0xee00
#define STATUS2 0x07
#define TIMER0 0x3e
#define TARGET0 0x42
#define MODULE_ENABLE 0x46
#define RESOLUTION 0x49
#define CHANNEL_ENABLE 0x4e

static struct device *parent;
static struct platform_device *controller;
static struct regmap *map;
static u8 registers[256] = {
	[0x00] = 1, [0x04] = 0x18, [0x05] = 0x07,
	[TIMER0] = 0x80, [TIMER0 + 1] = 0x80,
	[TARGET0] = 0x55, [TARGET0 + 1] = 0x55,
};
static bool fail_channels;
static bool over_temperature;
static unsigned int rejected_writes;
module_param(fail_channels, bool, 0644);
module_param(over_temperature, bool, 0644);

static int fixture_read(void *context, unsigned int reg, unsigned int *value)
{
	if (reg < FLASH_BASE || reg >= FLASH_BASE + sizeof(registers))
		return -EINVAL;
	*value = registers[reg - FLASH_BASE];
	if (reg == FLASH_BASE + STATUS2 && READ_ONCE(over_temperature))
		*value |= BIT(4);
	return 0;
}

static int fixture_write(void *context, unsigned int reg, unsigned int value)
{
	if (reg < FLASH_BASE || reg >= FLASH_BASE + sizeof(registers))
		return -EINVAL;
	if (reg == FLASH_BASE + CHANNEL_ENABLE && value && READ_ONCE(fail_channels)) {
		WRITE_ONCE(rejected_writes, rejected_writes + 1);
		return -EIO;
	}
	WRITE_ONCE(registers[reg - FLASH_BASE], value);
	return 0;
}

static const struct regmap_config fixture_map = {
	.reg_bits = 16,
	.val_bits = 8,
	.max_register = FLASH_BASE + sizeof(registers) - 1,
	.reg_read = fixture_read,
	.reg_write = fixture_write,
};

static int show_state(char *buf, const struct kernel_param *param)
{
	return sysfs_emit(buf, "module=%02x channels=%02x resolution=%02x target=%02x/%02x timer=%02x/%02x rejected=%u\n",
			  READ_ONCE(registers[MODULE_ENABLE]), READ_ONCE(registers[CHANNEL_ENABLE]),
			  READ_ONCE(registers[RESOLUTION]), READ_ONCE(registers[TARGET0]),
			  READ_ONCE(registers[TARGET0 + 1]), READ_ONCE(registers[TIMER0]),
			  READ_ONCE(registers[TIMER0 + 1]), READ_ONCE(rejected_writes));
}

static const struct kernel_param_ops state_ops = { .get = show_state };
module_param_cb(state, &state_ops, NULL, 0444);

static const struct property_entry controller_props[] = {
	PROPERTY_ENTRY_U32("reg", FLASH_BASE),
	{ }
};
static const struct software_node controller_node = {
	.name = "pm8550-flash-controller",
	.properties = controller_props,
};
static const u32 channels[] = { 1, 2 };
static const struct property_entry led_props[] = {
	PROPERTY_ENTRY_STRING("function", LED_FUNCTION_FLASH),
	PROPERTY_ENTRY_U32("color", LED_COLOR_ID_WHITE),
	PROPERTY_ENTRY_U32_ARRAY("led-sources", channels),
	PROPERTY_ENTRY_U32("led-max-microamp", 500000),
	PROPERTY_ENTRY_U32("flash-max-microamp", 2000000),
	PROPERTY_ENTRY_U32("flash-max-timeout-us", 1280000),
	{ }
};
static const struct software_node led_node = {
	.name = "led-0",
	.parent = &controller_node,
	.properties = led_props,
};
static const struct software_node * const fixture_nodes[] = {
	&controller_node, &led_node, NULL,
};

static int __init fixture_init(void)
{
	int ret;

	if (!of_machine_is_compatible("linux,dummy-virt"))
		return -ENODEV;
	parent = root_device_register("salami-pmic-torch-fixture");
	if (IS_ERR(parent))
		return PTR_ERR(parent);
	map = regmap_init(parent, NULL, NULL, &fixture_map);
	if (IS_ERR(map)) {
		ret = PTR_ERR(map);
		goto unregister_parent;
	}
	ret = software_node_register_node_group(fixture_nodes);
	if (ret)
		goto exit_regmap;
	controller = platform_device_alloc("leds-qcom-flash", PLATFORM_DEVID_NONE);
	if (!controller) {
		ret = -ENOMEM;
		goto unregister_nodes;
	}
	controller->dev.parent = parent;
	ret = device_add_software_node(&controller->dev, &controller_node);
	if (ret)
		goto put_device;
	ret = platform_device_add(controller);
	if (!ret)
		return 0;
	device_remove_software_node(&controller->dev);
put_device:
	platform_device_put(controller);
unregister_nodes:
	software_node_unregister_node_group(fixture_nodes);
exit_regmap:
	regmap_exit(map);
unregister_parent:
	root_device_unregister(parent);
	return ret;
}

static void __exit fixture_exit(void)
{
	platform_device_del(controller);
	device_remove_software_node(&controller->dev);
	platform_device_put(controller);
	software_node_unregister_node_group(fixture_nodes);
	regmap_exit(map);
	root_device_unregister(parent);
}

module_init(fixture_init);
module_exit(fixture_exit);
MODULE_DESCRIPTION("Salami QEMU PM8550 flash register fixture");
MODULE_LICENSE("GPL");
