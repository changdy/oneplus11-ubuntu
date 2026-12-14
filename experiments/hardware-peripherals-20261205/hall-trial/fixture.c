// SPDX-License-Identifier: GPL-2.0-only
#include <linux/i2c.h>
#include <linux/irq.h>
#include <linux/irqdesc.h>
#include <linux/irqdomain.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/platform_device.h>

static int position = 1;
static DEFINE_MUTEX(fixture_lock);
static struct irq_domain *fixture_irqs;
static unsigned long measure_mask;
static unsigned long interrupt_mask;

/* Down/up counts. Both fixtures number the physical detents from top to bottom. */
static const s16 ist8801_counts[][2] = {
	{ 0, 90 }, { 0, 0 }, { 90, 0 },
	{ 0, 30 }, { 0, 31 }, { 30, 0 }, { 31, 0 },
};
static const s16 mxm1120_counts[][2] = {
	{ -59, -126 }, { -95, -91 }, { -134, -52 },
	{ -70, -100 }, { -70, -101 }, { -100, -70 }, { -101, -70 },
};

static bool only_upper;
module_param(only_upper, bool, 0444);

static bool mxm1120;
module_param(mxm1120, bool, 0444);

static int position_set(const char *value, const struct kernel_param *param)
{
	unsigned int hardware_irq, irq;
	int next, ret;

	ret = kstrtoint(value, 0, &next);
	if (ret)
		return ret;
	if (next < 0 || next >= ARRAY_SIZE(ist8801_counts))
		return -EINVAL;
	guard(mutex)(&fixture_lock);
	WRITE_ONCE(position, next);
	if (fixture_irqs) {
		for (hardware_irq = 0; hardware_irq < 2; hardware_irq++) {
			irq = irq_find_mapping(fixture_irqs, hardware_irq);
			if (irq && test_bit(hardware_irq, &interrupt_mask) &&
			    !irqd_irq_disabled(irq_get_irq_data(irq)))
				generic_handle_irq_safe(irq);
		}
	}
	return 0;
}

static const struct kernel_param_ops position_ops = {
	.set = position_set,
	.get = param_get_int,
};
module_param_cb(position, &position_ops, &position, 0644);

static int sampling_get(char *buffer, const struct kernel_param *param)
{
	return sysfs_emit(buffer, "%lu %lu\n", READ_ONCE(measure_mask),
			  READ_ONCE(interrupt_mask));
}

static const struct kernel_param_ops sampling_ops = { .get = sampling_get };
module_param_cb(sampling, &sampling_ops, NULL, 0444);

static int fixture_irq_type(struct irq_data *data, unsigned int type)
{
	return type == IRQ_TYPE_EDGE_FALLING ? 0 : -EINVAL;
}

static void fixture_irq_nop(struct irq_data *data)
{
}

static struct irq_chip fixture_irq_chip = {
	.name = "salami-hall-fixture",
	.irq_mask = fixture_irq_nop,
	.irq_unmask = fixture_irq_nop,
	.irq_set_type = fixture_irq_type,
};

static int fixture_irq_map(struct irq_domain *domain, unsigned int irq,
			   irq_hw_number_t hardware_irq)
{
	irq_set_chip_and_handler(irq, &fixture_irq_chip, handle_simple_irq);
	return 0;
}

static const struct irq_domain_ops fixture_irq_ops = {
	.map = fixture_irq_map,
	.xlate = irq_domain_xlate_twocell,
};

static int fixture_transfer(struct i2c_adapter *adapter, struct i2c_msg *msg,
			    int count)
{
	unsigned int address = msg[0].addr;
	unsigned int upper = mxm1120 ? 0x0d : 0x19;
	unsigned int lower = mxm1120 ? 0x0c : 0x18;
	unsigned int hall = address == upper;
	unsigned int reg;
	int current_position;
	s16 sample;

	if (address != upper && (address != lower || only_upper))
		return -ENXIO;
	if (msg[0].flags & I2C_M_RD || msg[0].len < 1)
		return -EOPNOTSUPP;
	reg = msg[0].buf[0];
	if (count == 1) {
		if (mxm1120 && reg == 0x02 && msg[0].len == 5)
			return 1;
		if (msg[0].len != 2)
			return -EOPNOTSUPP;
		if (mxm1120 && reg == 0x08)
			assign_bit(hall, &measure_mask, msg[0].buf[1] & 1);
		if (mxm1120 && reg == 0x01)
			assign_bit(hall, &interrupt_mask, msg[0].buf[1] & 0x80);
		return 1;
	}
	if (count != 2 || msg[0].len != 1 || !(msg[1].flags & I2C_M_RD) ||
	    address != msg[1].addr)
		return -EOPNOTSUPP;

	if (msg[1].len == 1) {
		msg[1].buf[0] = reg == 0x09 ? (mxm1120 ? 0x9c : 0x81) : 0;
		return 2;
	}
	if (msg[1].len != 3 || reg != 0x10)
		return -EOPNOTSUPP;

	current_position = READ_ONCE(position);
	if (mxm1120) {
		msg[1].buf[0] = test_bit(hall, &measure_mask);
		sample = mxm1120_counts[current_position][hall];
		msg[1].buf[1] = sample;
		msg[1].buf[2] = (sample & 0x300) >> 2;
		return 2;
	}
	sample = ist8801_counts[current_position][hall];
	msg[1].buf[0] = 1;
	msg[1].buf[1] = sample;
	msg[1].buf[2] = sample >> 8;
	return 2;
}

static u32 fixture_functions(struct i2c_adapter *adapter)
{
	return I2C_FUNC_I2C | I2C_FUNC_SMBUS_EMUL;
}

static const struct i2c_algorithm fixture_algorithm = {
	.master_xfer = fixture_transfer,
	.functionality = fixture_functions,
};

static void fixture_irq_cleanup(void *data)
{
	struct irq_domain *domain = data;
	unsigned int i, irq;

	guard(mutex)(&fixture_lock);
	fixture_irqs = NULL;
	for (i = 0; i < 2; i++) {
		irq = irq_find_mapping(domain, i);
		if (irq)
			irq_dispose_mapping(irq);
	}
	irq_domain_remove(domain);
}

static int fixture_probe(struct platform_device *pdev)
{
	struct i2c_adapter *adapter;
	struct irq_domain *domain;
	int ret;

	adapter = devm_kzalloc(&pdev->dev, sizeof(*adapter), GFP_KERNEL);
	if (!adapter)
		return -ENOMEM;
	if (mxm1120) {
		domain = irq_domain_create_linear(dev_fwnode(&pdev->dev), 2, &fixture_irq_ops, NULL);
		if (!domain)
			return -ENOMEM;
		mutex_lock(&fixture_lock);
		fixture_irqs = domain;
		mutex_unlock(&fixture_lock);
		ret = devm_add_action_or_reset(&pdev->dev, fixture_irq_cleanup, domain);
		if (ret)
			return ret;
	}
	adapter->owner = THIS_MODULE;
	adapter->algo = &fixture_algorithm;
	adapter->dev.parent = &pdev->dev;
	adapter->dev.of_node = pdev->dev.of_node;
	strscpy(adapter->name, "Salami QEMU hall fixture");
	platform_set_drvdata(pdev, adapter);
	return i2c_add_adapter(adapter);
}

static void fixture_remove(struct platform_device *pdev)
{
	i2c_del_adapter(platform_get_drvdata(pdev));
}

static const struct of_device_id fixture_of_match[] = {
	{ .compatible = "salami,qemu-hall-fixture" },
	{ }
};

static struct platform_driver fixture_driver = {
	.probe = fixture_probe,
	.remove = fixture_remove,
	.driver = {
		.name = "salami-hall-fixture",
		.of_match_table = fixture_of_match,
	},
};
module_platform_driver(fixture_driver);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Simulated I2C Hall pair for Salami slider tests");
