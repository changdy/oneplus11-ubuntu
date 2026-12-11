// SPDX-License-Identifier: GPL-2.0-only
/* OnePlus 10 Pro alert slider with two Magnachip MXM1120 Hall sensors. */
#include <linux/component.h>
#include <linux/delay.h>
#include <linux/gpio/consumer.h>
#include <linux/i2c.h>
#include <linux/input.h>
#include <linux/interrupt.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/regulator/consumer.h>
#include <linux/workqueue.h>

#define MXM_PERSINT	0x00
#define MXM_INTSRS	0x01
#define MXM_LTHL	0x02
#define MXM_OPF		0x08
#define MXM_DID		0x09
#define MXM_ST1		0x10
#define MXM_DEVICE_ID	0x9c
#define MXM_INT_ENABLE	BIT(7)
#define MXM_MEASURE	BIT(0) /* 20 Hz, 10 bit */
#define MXM_CLEAR_IRQ	0x11 /* persistence 1, clear latch */
#define DOWN_HALL	0
#define UP_HALL		1

struct hall {
	struct i2c_client *client;
	int irq;
};

struct slider {
	struct hall *hall[2];
	struct regulator_bulk_data supply[2];
	struct input_dev *input;
	struct delayed_work refresh;
	struct mutex bind_lock;
	bool running;
};

static int hall_write(struct hall *h, u8 reg, u8 value)
{
	return i2c_smbus_write_byte_data(h->client, reg, value);
}

static int hall_read(struct hall *h, int *value)
{
	u8 data[3];
	int ret;

	ret = i2c_smbus_read_i2c_block_data(h->client, MXM_ST1, sizeof(data), data);
	if (ret != sizeof(data))
		return ret < 0 ? ret : -EIO;
	if (!(data[0] & BIT(0)))
		return -EAGAIN;
	*value = sign_extend32(data[1] | ((data[2] & 0xc0) << 2), 9);
	return 0;
}

static int hall_window(struct hall *h, int value)
{
	int low = max(value - 10, -512), high = min(value + 10, 511);
	u8 window[] = { low, (low & 0x300) >> 2, high, (high & 0x300) >> 2 };
	int ret;

	ret = i2c_smbus_write_i2c_block_data(h->client, MXM_LTHL,
					     sizeof(window), window);
	if (ret)
		return ret;
	return hall_write(h, MXM_PERSINT, MXM_CLEAR_IRQ);
}

static int slider_update(struct slider *s)
{
	int value[2], delta, profile, i, ret;

	for (i = 0; i < ARRAY_SIZE(value); i++) {
		ret = hall_read(s->hall[i], &value[i]);
		if (ret)
			return ret;
	}
	for (i = 0; i < ARRAY_SIZE(value); i++) {
		ret = hall_window(s->hall[i], value[i]);
		if (ret)
			return ret;
	}

	/* Factory boot classifier for the paired, same-polarity magnets. */
	delta = abs(value[UP_HALL]) - abs(value[DOWN_HALL]);
	if (delta > 30)
		profile = SND_PROFILE_SILENT;
	else if (delta < -30)
		profile = SND_PROFILE_RING;
	else
		profile = SND_PROFILE_VIBRATE;
	input_report_abs(s->input, ABS_SND_PROFILE, profile);
	input_sync(s->input);
	return 0;
}

static void slider_refresh(struct work_struct *work)
{
	struct slider *s = container_of(to_delayed_work(work), struct slider, refresh);
	int ret = slider_update(s);

	if (ret) {
		if (ret != -EAGAIN)
			dev_warn_ratelimited(&s->hall[0]->client->dev, "sample failed: %d\n", ret);
		schedule_delayed_work(&s->refresh, msecs_to_jiffies(ret == -EAGAIN ? 65 : 1000));
	}
}

static irqreturn_t slider_irq(int irq, void *data)
{
	struct slider *s = data;

	/* Wait for both converters to acquire the new detent. */
	mod_delayed_work(system_wq, &s->refresh, msecs_to_jiffies(70));
	return IRQ_HANDLED;
}

static void slider_power_off(struct slider *s)
{
	int i;

	for (i = 0; i < ARRAY_SIZE(s->hall); i++) {
		hall_write(s->hall[i], MXM_INTSRS, 0);
		hall_write(s->hall[i], MXM_OPF, 0);
	}
	regulator_bulk_disable(ARRAY_SIZE(s->supply), s->supply);
}

static int slider_start(struct input_dev *input)
{
	struct slider *s = input_get_drvdata(input);
	int i, ret;

	/* The two ICs share VDD and VIO; bring up VDD first. */
	ret = regulator_enable(s->supply[0].consumer);
	if (ret)
		return ret;
	msleep(20);
	ret = regulator_enable(s->supply[1].consumer);
	if (ret) {
		regulator_disable(s->supply[0].consumer);
		return ret;
	}
	msleep(20);
	for (i = 0; i < ARRAY_SIZE(s->hall); i++) {
		ret = i2c_smbus_read_byte_data(s->hall[i]->client, MXM_DID);
		if (ret != MXM_DEVICE_ID) {
			ret = ret < 0 ? ret : -ENODEV;
			goto disable_supplies;
		}
	}
	for (i = 0; i < ARRAY_SIZE(s->hall); i++) {
		ret = hall_write(s->hall[i], MXM_INTSRS, 0);
		if (ret)
			goto power_off;
		ret = hall_write(s->hall[i], MXM_OPF, MXM_MEASURE);
		if (ret)
			goto power_off;
	}
	msleep(80);
	ret = slider_update(s);
	if (ret)
		goto power_off;
	for (i = 0; i < ARRAY_SIZE(s->hall); i++) {
		ret = hall_write(s->hall[i], MXM_INTSRS, MXM_INT_ENABLE);
		if (ret)
			goto power_off;
	}
	for (i = 0; i < ARRAY_SIZE(s->hall); i++)
		enable_irq(s->hall[i]->irq);
	s->running = true;
	/* Pick up a move between initial sampling and enabling the IRQs. */
	schedule_delayed_work(&s->refresh, msecs_to_jiffies(80));
	return 0;

power_off:
	slider_power_off(s);
	return ret;
disable_supplies:
	regulator_bulk_disable(ARRAY_SIZE(s->supply), s->supply);
	return ret;
}

static void slider_stop(struct input_dev *input)
{
	struct slider *s = input_get_drvdata(input);
	int i;

	if (!s->running)
		return;
	for (i = 0; i < ARRAY_SIZE(s->hall); i++)
		disable_irq(s->hall[i]->irq);
	cancel_delayed_work_sync(&s->refresh);
	slider_power_off(s);
	s->running = false;
}

static int upper_bind(struct device *dev, struct device *master, void *data)
{
	struct slider *s = data;

	s->hall[UP_HALL] = dev_get_drvdata(dev);
	return 0;
}

static const struct component_ops upper_ops = {
	.bind = upper_bind,
};

static int slider_bind(struct device *dev)
{
	struct slider *s = dev_get_drvdata(dev);
	struct input_dev *input;
	int i, ret;

	guard(mutex)(&s->bind_lock);
	ret = component_bind_all(dev, s);
	if (ret)
		return ret;
	input = input_allocate_device();
	if (!input) {
		ret = -ENOMEM;
		goto unbind;
	}
	input->name = "Alert slider";
	input->id.bustype = BUS_I2C;
	input->dev.parent = dev;
	input->open = slider_start;
	input->close = slider_stop;
	input_set_drvdata(input, s);
	input_set_abs_params(input, ABS_SND_PROFILE, SND_PROFILE_SILENT, SND_PROFILE_RING, 0, 0);
	s->input = input;
	for (i = 0; i < ARRAY_SIZE(s->hall); i++) {
		ret = request_irq(s->hall[i]->irq, slider_irq,
				  IRQF_TRIGGER_FALLING | IRQF_NO_AUTOEN, "mxm1120-slider", s);
		if (ret)
			goto free_irqs;
	}
	ret = input_register_device(input);
	if (!ret)
		return 0;
free_irqs:
	while (i--)
		free_irq(s->hall[i]->irq, s);
	input_free_device(input);
	s->input = NULL;
unbind:
	component_unbind_all(dev, s);
	return ret;
}

static void slider_unbind(struct device *dev)
{
	struct slider *s = dev_get_drvdata(dev);
	int i;

	guard(mutex)(&s->bind_lock);
	input_unregister_device(s->input);
	s->input = NULL;
	for (i = 0; i < ARRAY_SIZE(s->hall); i++)
		free_irq(s->hall[i]->irq, s);
	component_unbind_all(dev, s);
}

static const struct component_master_ops slider_ops = {
	.bind = slider_bind,
	.unbind = slider_unbind,
};

static bool is_upper(struct device *dev)
{
	return of_device_is_compatible(dev->of_node, "oplus,hall-mxm1120,up");
}

static int hall_probe(struct i2c_client *client)
{
	struct device *dev = &client->dev;
	struct component_match *match = NULL;
	struct device_node *node;
	struct gpio_desc *gpio;
	struct slider *s;
	struct hall *h;
	int ret;

	if (!i2c_check_functionality(client->adapter, I2C_FUNC_SMBUS_BYTE_DATA |
				     I2C_FUNC_SMBUS_I2C_BLOCK))
		return -EOPNOTSUPP;
	h = devm_kzalloc(dev, sizeof(*h), GFP_KERNEL);
	if (!h)
		return -ENOMEM;
	h->client = client;
	h->irq = client->irq;
	if (!h->irq) {
		/* Shipped boot DTs have only the vendor IRQ GPIO property. */
		gpio = devm_gpiod_get(dev, "dhall,irq", GPIOD_IN);
		if (IS_ERR(gpio))
			return dev_err_probe(dev, PTR_ERR(gpio), "IRQ GPIO\n");
		h->irq = gpiod_to_irq(gpio);
		if (h->irq < 0)
			return h->irq;
	}
	if (is_upper(dev)) {
		i2c_set_clientdata(client, h);
		return component_add(dev, &upper_ops);
	}
	s = devm_kzalloc(dev, sizeof(*s), GFP_KERNEL);
	if (!s)
		return -ENOMEM;
	s->hall[DOWN_HALL] = h;
	s->supply[0].supply = "vdd";
	s->supply[1].supply = "vio";
	ret = devm_regulator_bulk_get(dev, ARRAY_SIZE(s->supply), s->supply);
	if (ret)
		return dev_err_probe(dev, ret, "Hall supplies\n");
	mutex_init(&s->bind_lock);
	INIT_DELAYED_WORK(&s->refresh, slider_refresh);
	i2c_set_clientdata(client, s);
	node = of_get_compatible_child(dev->of_node->parent, "oplus,hall-mxm1120,up");
	if (!node)
		return -ENODEV;
	component_match_add_release(dev, &match, component_release_of, component_compare_of, node);
	return component_master_add_with_match(dev, &slider_ops, match);
}

static void hall_remove(struct i2c_client *client)
{
	if (is_upper(&client->dev))
		component_del(&client->dev, &upper_ops);
	else
		component_master_del(&client->dev, &slider_ops);
}

static int slider_suspend(struct device *dev)
{
	struct slider *s = dev_get_drvdata(dev);

	if (is_upper(dev))
		return 0;
	guard(mutex)(&s->bind_lock);
	if (s->input) {
		guard(mutex)(&s->input->mutex);
		slider_stop(s->input);
	}
	return 0;
}

static int slider_resume(struct device *dev)
{
	struct slider *s = dev_get_drvdata(dev);

	if (is_upper(dev))
		return 0;
	guard(mutex)(&s->bind_lock);
	if (s->input) {
		guard(mutex)(&s->input->mutex);
		if (input_device_enabled(s->input))
			return slider_start(s->input);
	}
	return 0;
}
static DEFINE_SIMPLE_DEV_PM_OPS(slider_pm, slider_suspend, slider_resume);

static const struct of_device_id hall_of_match[] = {
	{ .compatible = "oplus,hall-mxm1120,up" },
	{ .compatible = "oplus,hall-mxm1120,down" },
	{}
};
MODULE_DEVICE_TABLE(of, hall_of_match);

static struct i2c_driver hall_driver = {
	.driver = { .name = "mxm1120-slider", .of_match_table = hall_of_match,
		    .pm = pm_sleep_ptr(&slider_pm) },
	.probe = hall_probe,
	.remove = hall_remove,
};
module_i2c_driver(hall_driver);

MODULE_DESCRIPTION("Magnachip MXM1120 paired Hall alert slider");
MODULE_LICENSE("GPL");
