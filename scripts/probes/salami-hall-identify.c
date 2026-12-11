// SPDX-License-Identifier: GPL-2.0-only
#include <linux/delay.h>
#include <linux/i2c.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/regulator/consumer.h>

#define IST8801_PAIR (BIT(0) | BIT(1))
#define MXM1120_PAIR (BIT(2) | BIT(3))

static int identify_pair(struct device *dev, struct i2c_client **clients, const char **pair)
{
	static const u8 ids[] = { 0x81, 0x81, 0x9c, 0x9c };
	unsigned int present = 0, matched = 0, i;
	int id;

	for (i = 0; i < ARRAY_SIZE(ids); i++) {
		id = i2c_smbus_read_byte_data(clients[i], 0x09);
		if (id == -ENXIO || id == -EREMOTEIO)
			continue;
		if (id < 0)
			return dev_err_probe(dev, id, "Hall ID read failed at 0x%02x\n",
					     clients[i]->addr);
		dev_info(dev, "Hall address 0x%02x ID 0x%02x\n", clients[i]->addr, id);
		present |= BIT(i);
		if (id == ids[i])
			matched |= BIT(i);
	}
	if (present != matched || (matched != IST8801_PAIR && matched != MXM1120_PAIR))
		return dev_err_probe(dev, -ENODEV, "Expected exactly one complete Hall pair\n");
	*pair = matched == IST8801_PAIR ? "IST8801" : "MXM1120";
	return 0;
}

static struct i2c_client *get_idle_client(struct device *dev, struct i2c_adapter *adapter,
					unsigned int index, u8 address)
{
	struct device_node *node;
	struct i2c_client *client;
	int ret = -EBUSY;

	node = of_parse_phandle(dev->of_node, "hall-clients", index);
	if (!node)
		return ERR_PTR(-EINVAL);
	client = of_find_i2c_device_by_node(node);
	of_node_put(node);
	if (!client)
		return ERR_PTR(-EPROBE_DEFER);

	if (client->adapter != adapter || client->addr != address ||
	    (client->flags & I2C_CLIENT_TEN)) {
		ret = -EINVAL;
		goto put_client;
	}

	if (!device_trylock(&client->dev))
		goto put_client;
	if (!client->dev.driver)
		return client;
	device_unlock(&client->dev);

put_client:
	put_device(&client->dev);
	return ERR_PTR(ret);
}

static ssize_t pair_show(struct device *dev, struct device_attribute *attribute, char *buf)
{
	return sysfs_emit(buf, "%s\n", (const char *)dev_get_drvdata(dev));
}
static DEVICE_ATTR_RO(pair);

static struct attribute *hall_identify_attrs[] = {
	&dev_attr_pair.attr,
	NULL,
};
ATTRIBUTE_GROUPS(hall_identify);

static int hall_identify_probe(struct platform_device *pdev)
{
	static const u8 addresses[] = { 0x18, 0x19, 0x0c, 0x0d };
	struct device *dev = &pdev->dev;
	struct i2c_client *clients[ARRAY_SIZE(addresses)];
	struct regulator *vdd, *vio;
	struct i2c_adapter *adapter;
	struct device_node *bus;
	const char *pair = NULL;
	bool declared = of_property_present(dev->of_node, "hall-clients");
	unsigned int i = 0;
	int ret, off;

	if (!of_property_present(dev->of_node, "vdd-supply") ||
	    !of_property_present(dev->of_node, "vio-supply"))
		return -EINVAL;
	vdd = devm_regulator_get(dev, "vdd");
	if (IS_ERR(vdd))
		return dev_err_probe(dev, PTR_ERR(vdd), "Cannot get Hall VDD\n");
	vio = devm_regulator_get(dev, "vio");
	if (IS_ERR(vio))
		return dev_err_probe(dev, PTR_ERR(vio), "Cannot get Hall VIO\n");
	if (of_property_present(dev->of_node, "i2c-bus")) {
		bus = of_parse_phandle(dev->of_node, "i2c-bus", 0);
	} else {
		struct device_node *client __free(device_node) =
			of_parse_phandle(dev->of_node, "hall-clients", 0);

		/* An overlay cannot add a phandle to an existing I2C node. */
		bus = of_get_parent(client);
	}
	if (!bus)
		return -EINVAL;
	adapter = of_get_i2c_adapter_by_node(bus);
	of_node_put(bus);
	if (!adapter)
		return -EPROBE_DEFER;

	for (; i < ARRAY_SIZE(addresses); i++) {
		if (declared)
			clients[i] = get_idle_client(dev, adapter, i, addresses[i]);
		else
			clients[i] = i2c_new_dummy_device(adapter, addresses[i]);
		if (IS_ERR(clients[i])) {
			ret = dev_err_probe(dev, PTR_ERR(clients[i]),
					    "Cannot reserve Hall address 0x%02x\n", addresses[i]);
			goto unregister;
		}
	}

	ret = regulator_enable(vdd);
	if (ret)
		goto unregister;
	msleep(20);
	ret = regulator_enable(vio);
	if (ret)
		goto disable_vdd;
	msleep(20);
	ret = identify_pair(dev, clients, &pair);
	off = regulator_disable(vio);
	if (off) {
		dev_err(dev, "Cannot release Hall VIO: %d\n", off);
		if (!ret)
			ret = off;
	}
disable_vdd:
	off = regulator_disable(vdd);
	if (off) {
		dev_err(dev, "Cannot release Hall VDD: %d\n", off);
		if (!ret)
			ret = off;
	}
unregister:
	while (i) {
		struct i2c_client *client = clients[--i];

		if (declared) {
			device_unlock(&client->dev);
			put_device(&client->dev);
		} else {
			i2c_unregister_device(client);
		}
	}
	i2c_put_adapter(adapter);
	if (!ret) {
		dev_set_drvdata(dev, (void *)pair);
		dev_info(dev, "Identified Hall pair: %s\n", pair);
	}
	return ret;
}

static const struct of_device_id hall_identify_of_match[] = {
	{ .compatible = "salami,hall-identify" },
	{ }
};
MODULE_DEVICE_TABLE(of, hall_identify_of_match);

static struct platform_driver hall_identify_driver = {
	.probe = hall_identify_probe,
	.driver = {
		.name = "salami-hall-identify",
		.of_match_table = hall_identify_of_match,
		.dev_groups = hall_identify_groups,
	},
};
module_platform_driver(hall_identify_driver);

MODULE_DESCRIPTION("Read-only Hall pair identification for Salami trials");
MODULE_LICENSE("GPL");
