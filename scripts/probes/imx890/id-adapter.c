// SPDX-License-Identifier: GPL-2.0-only
#include <linux/i2c.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/unaligned.h>
#include <media/v4l2-ctrls.h>
#include <media/v4l2-subdev.h>

static unsigned short chip_id = 0x0891;
module_param(chip_id, ushort, 0644);

/* One synthetic sensor. The real CCI controller and the sensor's analogue
 * behaviour are not emulated. Accept only bounded register transactions.
 */
static u8 registers[65536];
static bool fail_mode;
static u16 timeout_after_write;
static unsigned short aux;
#ifdef PHB110_TEST_AUX
module_param(aux, ushort, 0444);
#endif
#ifdef PHB110_SALAMI_MODE
#define LINK_HZ 537600000
#define PLL_MULT 224
#else
#define LINK_HZ 708000000
#define PLL_MULT 295
#endif

static int fixture_transfer(struct i2c_adapter *adapter, struct i2c_msg *msg, int count)
{
	u16 id = READ_ONCE(chip_id);
	u16 addr = aux == 0x0581 || aux == 0x0709 ? 0x1a : 0x10;

	if (count == 1 && msg->addr == addr && !(msg->flags & I2C_M_RD) &&
	    msg->len >= 3 && msg->len <= 6) {
		u16 reg = get_unaligned_be16(msg->buf);

		if (reg + msg->len - 2 > sizeof(registers))
			return -EINVAL;
		if (fail_mode && reg == (aux ? 0x034c : 0x0114))
			return -EIO;
		memcpy(registers + reg, msg->buf + 2, msg->len - 2);
		if (timeout_after_write && reg == timeout_after_write) {
			timeout_after_write = 0;
			return -ETIMEDOUT;
		}
		return 1;
	}

	if (count == 2 && msg[0].addr == 0x10 && msg[1].addr == 0x10 &&
	    !msg[0].flags && msg[1].flags == I2C_M_RD && msg[0].len == 2 && msg[1].len == 1) {
		u16 reg = get_unaligned_be16(msg[0].buf);

		if (reg != 0x0100 && reg != 0x0005)
			return -EINVAL;
		msg[1].buf[0] = registers[reg];
		return count;
	}
	if (count != 2 || msg[0].addr != addr || msg[1].addr != addr ||
	    msg[0].flags & I2C_M_RD || !(msg[1].flags & I2C_M_RD) ||
	    msg[0].len != 2 || msg[1].len != 2 ||
	    msg[0].buf[0] != 0 || msg[0].buf[1] != (aux == 0x3109 ? 0 : 0x16))
		return -EOPNOTSUPP;

	msg[1].buf[0] = id >> 8;
	msg[1].buf[1] = id & 0xff;
	dev_info(&adapter->dev, "virtual %s ID register returned 0x%04x\n",
		 aux ? "aux" : "IMX890", id);
	return count;
}

static u32 fixture_capabilities(struct i2c_adapter *adapter)
{
	return I2C_FUNC_I2C;
}

static const struct i2c_algorithm fixture_algorithm = {
	.xfer = fixture_transfer,
	.functionality = fixture_capabilities,
};

static int run_stream(struct v4l2_subdev *sd)
{
	struct v4l2_ctrl *pattern = v4l2_ctrl_find(sd->ctrl_handler, V4L2_CID_TEST_PATTERN);
	struct v4l2_ctrl *exposure = v4l2_ctrl_find(sd->ctrl_handler, V4L2_CID_EXPOSURE);
	struct v4l2_ctrl *gain = v4l2_ctrl_find(sd->ctrl_handler, V4L2_CID_ANALOGUE_GAIN);
	int ret;

	if (!gain || !exposure || (!aux && !pattern) ||
	    v4l2_get_link_freq(sd->entity.pads, 160, 42) !=
	    (aux == 0x3109 ? 563200000 : aux == 0x0581 ? 421200000 :
	     aux == 0x0709 ? 379800000 : LINK_HZ))
		return -EINVAL;

	fail_mode = true;
	ret = v4l2_subdev_enable_streams(sd, 0, 1);
	fail_mode = false;
	if (ret != -EIO || registers[0x0100])
		return -EINVAL;
	pr_info("fixture: failed mode write prevented STREAMON\n");

	ret = v4l2_subdev_enable_streams(sd, 0, 1);
	if (ret)
		return ret;
	ret = -EINVAL;
	if (aux) {
		u16 w = aux == 0x3109 ? 2304 : aux == 0x0581 ? 4000 : 3136;
		u16 h = aux == 0x3109 ? 1728 : aux == 0x0581 ? 3000 : 2352;
		int high_gain = (aux == 0x3109) ? 512 : 960;

		if (registers[0x0100] != 1 || get_unaligned_be16(registers + 0x034c) != w ||
		    get_unaligned_be16(registers + 0x034e) != h ||
		    registers[0x0114] != (aux == 0x0581 ? 2 : 3) ||
		    v4l2_ctrl_s_ctrl(exposure, 2200) || get_unaligned_be16(registers + 0x0202) != 2200 ||
		    v4l2_ctrl_s_ctrl(exposure, 100) || get_unaligned_be16(registers + 0x0202) != 100 ||
		    v4l2_ctrl_s_ctrl(gain, 128) || get_unaligned_be16(registers + 0x0204) != 128 ||
		    v4l2_ctrl_s_ctrl(gain, high_gain) || get_unaligned_be16(registers + 0x0204) != high_gain)
			goto stop;
		timeout_after_write = 0x0202;
		if (v4l2_ctrl_s_ctrl(exposure, 2200) != -ETIMEDOUT ||
		    get_unaligned_be16(registers + 0x0202) != 2200 ||
		    v4l2_ctrl_s_ctrl(exposure, 100) || get_unaligned_be16(registers + 0x0202) != 100)
			goto stop;
		timeout_after_write = 0x0204;
		if (v4l2_ctrl_s_ctrl(gain, 64) != -ETIMEDOUT ||
		    get_unaligned_be16(registers + 0x0204) != 64 ||
		    v4l2_ctrl_s_ctrl(gain, 128) || get_unaligned_be16(registers + 0x0204) != 128)
			goto stop;
		pr_info("PASS virtual restore exposure and gain after late timeout\n");
		ret = 0;
		goto stop;
	}
	if (registers[0x0100] != 1 || registers[0x0114] != 2 ||
	    get_unaligned_be16(registers + 0x0112) != 0x0a0a ||
	    get_unaligned_be16(registers + 0x034c) != 4096 ||
	    get_unaligned_be16(registers + 0x034e) != 3072 ||
	    get_unaligned_be16(registers + 0x030e) != PLL_MULT)
		goto stop;
	if (v4l2_ctrl_s_ctrl(pattern, 2) || get_unaligned_be16(registers + 0x0600) != 2 ||
	    v4l2_ctrl_s_ctrl(pattern, 0) || get_unaligned_be16(registers + 0x0600) ||
	    v4l2_ctrl_s_ctrl(exposure, 100) || get_unaligned_be16(registers + 0x0202) != 100 ||
	    v4l2_ctrl_s_ctrl(exposure, 3400) || get_unaligned_be16(registers + 0x0202) != 3400 ||
	    v4l2_ctrl_s_ctrl(gain, 128) || get_unaligned_be16(registers + 0x0204) != 128)
		goto stop;
	ret = 0;
stop:
	if (v4l2_subdev_disable_streams(sd, 0, 1) || registers[0x0100])
		return -EIO;
	return ret;
}

static ssize_t exercise_store(struct device *dev, struct device_attribute *attr,
			      const char *buf, size_t len)
{
	struct device_node *node = of_get_child_by_name(dev->of_node, "camera");
	struct i2c_client *client = of_find_i2c_device_by_node(node);
	struct media_device media = { .dev = dev };
	struct v4l2_subdev *sd;
	int ret = -ENODEV;

	of_node_put(node);
	if (!client)
		return ret;
	device_lock(&client->dev);
	if (!client->dev.driver || strcmp(client->dev.driver->name, aux ? "phb110-aux" : "imx890"))
		goto out;
	sd = i2c_get_clientdata(client);
	media_device_init(&media);
	ret = media_device_register_entity(&media, &sd->entity);
	if (!ret) {
		ret = run_stream(sd);
		media_device_unregister_entity(&sd->entity);
	}
	media_device_cleanup(&media);
out:
	device_unlock(&client->dev);
	put_device(&client->dev);
	return ret ? ret : len;
}
static DEVICE_ATTR_WO(exercise);

static int fixture_probe(struct platform_device *pdev)
{
	struct i2c_adapter *adapter;
	int ret;

	if (!of_machine_is_compatible("linux,dummy-virt"))
		return -ENODEV;
	adapter = devm_kzalloc(&pdev->dev, sizeof(*adapter), GFP_KERNEL);
	if (!adapter)
		return -ENOMEM;
	strscpy(adapter->name, "virtual-imx890-identify", sizeof(adapter->name));
	adapter->owner = THIS_MODULE;
	adapter->algo = &fixture_algorithm;
	adapter->dev.parent = &pdev->dev;
	device_set_node(&adapter->dev, dev_fwnode(&pdev->dev));
	ret = devm_i2c_add_adapter(&pdev->dev, adapter);
	if (ret)
		return ret;
	return device_create_file(&pdev->dev, &dev_attr_exercise);
}

static void fixture_remove(struct platform_device *pdev)
{
	device_remove_file(&pdev->dev, &dev_attr_exercise);
}

static const struct of_device_id fixture_of_match[] = {
	{ .compatible = "salami,test-imx890-i2c" },
	{ }
};
MODULE_DEVICE_TABLE(of, fixture_of_match);

static struct platform_driver fixture_driver = {
	.probe = fixture_probe,
	.remove = fixture_remove,
	.driver = {
		.name = "salami-imx890-id-fixture",
		.of_match_table = fixture_of_match,
	},
};
module_platform_driver(fixture_driver);
MODULE_DESCRIPTION("I2C fixture for the IMX890 chip ID probe");
MODULE_LICENSE("GPL");
