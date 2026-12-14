#include <linux/input.h>
#include <linux/module.h>
#include <linux/platform_device.h>

static struct platform_device *fixture;
static struct input_dev *buttons[2];
static const char *const names[] = { "pmic_pwrkey", "gpio-keys" };
static const char *const paths[] = { "pmic_pwrkey/input0", "gpio-keys/input0" };
static const unsigned int codes[] = { KEY_POWER, KEY_VOLUMEDOWN };

static ssize_t send_store(struct device *dev, struct device_attribute *attr,
			  const char *buffer, size_t count)
{
	unsigned int index, value;

	if (sscanf(buffer, "%u %u", &index, &value) != 2 || index >= ARRAY_SIZE(buttons) || value > 1)
		return -EINVAL;
	input_report_key(buttons[index], codes[index], value);
	input_sync(buttons[index]);
	return count;
}
static DEVICE_ATTR_WO(send);

static int __init fixture_init(void)
{
	unsigned int i;
	int ret;

	fixture = platform_device_register_simple("salami-chord-fixture", -1, NULL, 0);
	if (IS_ERR(fixture))
		return PTR_ERR(fixture);
	for (i = 0; i < ARRAY_SIZE(buttons); i++) {
		buttons[i] = devm_input_allocate_device(&fixture->dev);
		if (!buttons[i]) {
			ret = -ENOMEM;
			goto error;
		}
		buttons[i]->name = names[i];
		buttons[i]->phys = paths[i];
		buttons[i]->id.bustype = BUS_HOST;
		input_set_capability(buttons[i], EV_KEY, codes[i]);
		ret = input_register_device(buttons[i]);
		if (ret)
			goto error;
	}
	ret = device_create_file(&fixture->dev, &dev_attr_send);
	if (!ret)
		return 0;
error:
	platform_device_unregister(fixture);
	return ret;
}

static void __exit fixture_exit(void)
{
	device_remove_file(&fixture->dev, &dev_attr_send);
	platform_device_unregister(fixture);
}

module_init(fixture_init);
module_exit(fixture_exit);
MODULE_DESCRIPTION("Salami screenshot button test devices");
MODULE_LICENSE("GPL");
