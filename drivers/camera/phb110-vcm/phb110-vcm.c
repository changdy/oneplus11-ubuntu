// SPDX-License-Identifier: GPL-2.0-only
/* PHB110 rear camera VCM actuator driver (AK7377 / DW9800S).
 * Uses verified COS15 PHB110_15.0.0.831(CN01) power sequences and init writes.
 */
#include <linux/delay.h>
#include <linux/i2c.h>
#include <linux/iopoll.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/regulator/consumer.h>
#include <media/v4l2-ctrls.h>
#include <media/v4l2-device.h>

#define PHB110_VCM_MAX_POS	1023
#define PHB110_VCM_RAMP_STEP	32
#define PHB110_VCM_RAMP_US	1000

struct vcm_chip {
	const char *name;
	u16 addr;
	u16 alt_addr;
	u8 status_reg;
	bool dw9800s;
	bool vio_first;
	unsigned int first_delay_ms;
	unsigned int second_delay_ms;
};

static const struct vcm_chip ak7377_chip = {
	.name = "ak7377",
	.addr = 0x74,
	.alt_addr = 0x0c,
	.status_reg = 0x02,
	.dw9800s = false,
	.vio_first = true,
	.first_delay_ms = 1,
	.second_delay_ms = 20,
};

static const struct vcm_chip dw9800s_chip = {
	.name = "dw9800s",
	.addr = 0x0c,
	.alt_addr = 0x0c,
	.status_reg = 0x05,
	.dw9800s = true,
	.vio_first = false,
	.first_delay_ms = 10,
	.second_delay_ms = 1,
};

struct phb110_vcm {
	struct v4l2_subdev sd;
	struct v4l2_ctrl_handler ctrls;
	struct v4l2_ctrl *focus;
	struct i2c_client *client;
	const struct vcm_chip *chip;
	struct regulator *cam_vio;
	struct regulator *cam_vaf;
	struct regulator *cam_vaux;
	struct mutex lock;
	unsigned int users;
	unsigned long enabled;
	u16 current_pos;
	bool active;
};

#define VCM_VIO_BIT	BIT(0)
#define VCM_VAF_BIT	BIT(1)
#define VCM_VAUX_BIT	BIT(2)

static inline struct phb110_vcm *sd_to_vcm(struct v4l2_subdev *sd)
{
	return container_of(sd, struct phb110_vcm, sd);
}

static int vcm_write(struct i2c_client *client, const u8 *buf, int len)
{
	int ret = i2c_master_send(client, buf, len);

	if (ret < 0)
		return ret;
	return ret == len ? 0 : -EIO;
}

static int vcm_read_reg(struct i2c_client *client, u8 reg, u8 *val)
{
	struct i2c_msg msgs[2] = {
		{ .addr = client->addr, .flags = 0, .len = 1, .buf = &reg },
		{ .addr = client->addr, .flags = I2C_M_RD, .len = 1, .buf = val },
	};
	int ret = i2c_transfer(client->adapter, msgs, 2);

	if (ret < 0)
		return ret;
	return ret == 2 ? 0 : -EIO;
}

static int dw9800s_check_status(struct i2c_client *client)
{
	u8 status = 0;
	int ret = vcm_read_reg(client, 0x05, &status);

	return ret ? ret : (status & 0x01);
}

static int vcm_set_pos(struct phb110_vcm *v, u16 pos)
{
	u8 buf[3];
	int ret, val;

	if (pos > PHB110_VCM_MAX_POS)
		return -EINVAL;
	if (v->chip->dw9800s) {
		ret = readx_poll_timeout(dw9800s_check_status, v->client, val,
					 val <= 0, 1000, 10000);
		if (ret || val < 0)
			return ret ? -EBUSY : val;
		buf[0] = 0x03;
		buf[1] = (pos >> 8) & 0x03;
		buf[2] = pos & 0xff;
	} else {
		/* AK7377 uses 10-bit code shifted left by 6 into 0x00..0x01. */
		u16 raw = pos << 6;

		buf[0] = 0x00;
		buf[1] = (raw >> 8) & 0xff;
		buf[2] = raw & 0xff;
	}
	ret = vcm_write(v->client, buf, 3);
	if (!ret)
		v->current_pos = pos;
	return ret;
}

static void vcm_power_off(struct phb110_vcm *v)
{
	if (v->enabled & VCM_VAUX_BIT) {
		regulator_disable(v->cam_vaux);
		v->enabled &= ~VCM_VAUX_BIT;
	}
	if (v->chip->vio_first) {
		if (v->enabled & VCM_VAF_BIT) {
			regulator_disable(v->cam_vaf);
			v->enabled &= ~VCM_VAF_BIT;
		}
		msleep(1);
		if (v->enabled & VCM_VIO_BIT) {
			regulator_disable(v->cam_vio);
			v->enabled &= ~VCM_VIO_BIT;
		}
	} else {
		if (v->enabled & VCM_VIO_BIT) {
			regulator_disable(v->cam_vio);
			v->enabled &= ~VCM_VIO_BIT;
		}
		msleep(1);
		if (v->enabled & VCM_VAF_BIT) {
			regulator_disable(v->cam_vaf);
			v->enabled &= ~VCM_VAF_BIT;
		}
	}
}

static int vcm_power_on(struct phb110_vcm *v)
{
	struct regulator *first = v->chip->vio_first ? v->cam_vio : v->cam_vaf;
	struct regulator *second = v->chip->vio_first ? v->cam_vaf : v->cam_vio;
	unsigned long first_bit = v->chip->vio_first ? VCM_VIO_BIT : VCM_VAF_BIT;
	unsigned long second_bit = v->chip->vio_first ? VCM_VAF_BIT : VCM_VIO_BIT;
	int ret;

	if (v->enabled)
		return -EBUSY;
	ret = regulator_enable(first);
	if (ret)
		return ret;
	v->enabled |= first_bit;
	if (v->chip->first_delay_ms)
		fsleep(v->chip->first_delay_ms * 1000);
	ret = regulator_enable(second);
	if (ret) {
		vcm_power_off(v);
		return ret;
	}
	v->enabled |= second_bit;
	if (v->cam_vaux) {
		ret = regulator_enable(v->cam_vaux);
		if (ret) {
			vcm_power_off(v);
			return ret;
		}
		v->enabled |= VCM_VAUX_BIT;
	}
	if (v->chip->second_delay_ms)
		fsleep(v->chip->second_delay_ms * 1000);
	return 0;
}

static int vcm_hw_init(struct phb110_vcm *v)
{
	int ret;

	if (v->chip->dw9800s) {
		static const struct { u8 reg, val; u16 delay_us; } seq[] = {
			{ 0x02, 0x01, 0 },
			{ 0x02, 0x00, 1000 },
			{ 0x02, 0x02, 0 },
			{ 0x06, 0x40, 0 },
			{ 0x07, 0x7a, 0 },
		};
		for (unsigned int i = 0; i < ARRAY_SIZE(seq); i++) {
			u8 buf[2] = { seq[i].reg, seq[i].val };

			ret = vcm_write(v->client, buf, 2);
			if (ret)
				return ret;
			if (seq[i].delay_us)
				fsleep(seq[i].delay_us);
		}
	} else {
		u8 standby[2] = { 0x02, 0x40 };
		u8 active[2] = { 0x02, 0x00 };

		ret = vcm_write(v->client, standby, 2);
		if (ret)
			return ret;
		fsleep(1000);
		ret = vcm_write(v->client, active, 2);
		if (ret)
			return ret;
		fsleep(1000);
	}
	return 0;
}

static int vcm_hw_standby(struct phb110_vcm *v)
{
	u8 buf[2] = { 0x02, v->chip->dw9800s ? 0x01 : 0x40 };

	return vcm_write(v->client, buf, 2);
}

static void vcm_ramp(struct phb110_vcm *v, u16 target)
{
	int pos = v->current_pos;

	while (pos != target) {
		if (pos < target)
			pos = min_t(int, pos + PHB110_VCM_RAMP_STEP, target);
		else
			pos = max_t(int, pos - PHB110_VCM_RAMP_STEP, target);
		if (vcm_set_pos(v, pos)) {
			dev_warn_ratelimited(&v->client->dev,
					     "%s ramp write failed at %d\n",
					     v->chip->name, pos);
			break;
		}
		fsleep(PHB110_VCM_RAMP_US);
	}
}

static int vcm_activate(struct phb110_vcm *v)
{
	u8 regval = 0;
	int ret;

	if (v->active)
		return 0;
	ret = vcm_power_on(v);
	if (ret)
		return ret;
	ret = vcm_hw_init(v);
	if (ret) {
		dev_err(&v->client->dev, "%s hw init failed: %d\n",
			v->chip->name, ret);
		vcm_power_off(v);
		return ret;
	}
	ret = vcm_read_reg(v->client, v->chip->status_reg, &regval);
	if (!ret)
		dev_info(&v->client->dev, "%s active reg 0x%02x=0x%02x\n",
			 v->chip->name, v->chip->status_reg, regval);
	else
		dev_warn(&v->client->dev, "%s status read failed: %d\n",
			 v->chip->name, ret);
	v->current_pos = 0;
	v->active = true;
	return 0;
}

static void vcm_deactivate(struct phb110_vcm *v)
{
	int ret;

	if (!v->active)
		return;
	if (v->chip->dw9800s) {
		ret = vcm_set_pos(v, 0);
		if (ret)
			dev_warn(&v->client->dev, "%s park failed: %d\n",
				 v->chip->name, ret);
		else
			fsleep(10000);
	} else {
		vcm_ramp(v, 0);
	}
	ret = vcm_hw_standby(v);
	if (ret)
		dev_warn(&v->client->dev, "%s standby write failed: %d\n",
			 v->chip->name, ret);
	vcm_power_off(v);
	v->active = false;
	dev_info(&v->client->dev, "%s stopped enabled=%lx\n",
		 v->chip->name, v->enabled);
}

static int vcm_s_ctrl(struct v4l2_ctrl *ctrl)
{
	struct phb110_vcm *v = container_of(ctrl->handler, struct phb110_vcm, ctrls);
	int ret = 0;

	if (ctrl->id != V4L2_CID_FOCUS_ABSOLUTE)
		return -EINVAL;
	mutex_lock(&v->lock);
	if (!v->active) {
		ret = vcm_activate(v);
		if (ret) {
			mutex_unlock(&v->lock);
			return ret;
		}
	}
	if (v->chip->dw9800s) {
		/* DW9800S uses hardware SAC3 damping; avoid redundant software stepping. */
		ret = vcm_set_pos(v, ctrl->val);
	} else {
		int target = ctrl->val;
		int pos = v->current_pos;

		while (pos != target) {
			if (pos < target)
				pos = min_t(int, pos + PHB110_VCM_RAMP_STEP, target);
			else
				pos = max_t(int, pos - PHB110_VCM_RAMP_STEP, target);
			ret = vcm_set_pos(v, pos);
			if (ret)
				break;
			if (pos != target)
				fsleep(PHB110_VCM_RAMP_US);
		}
	}
	mutex_unlock(&v->lock);
	return ret;
}

static const struct v4l2_ctrl_ops vcm_ctrl_ops = { .s_ctrl = vcm_s_ctrl };

static int vcm_open(struct v4l2_subdev *sd, struct v4l2_subdev_fh *fh)
{
	struct phb110_vcm *v = sd_to_vcm(sd);

	/* Defer power-on and I2C until first focus write so enumeration while
	 * the main sensor is off does not touch CCI0.
	 */
	mutex_lock(&v->lock);
	v->users++;
	mutex_unlock(&v->lock);
	return 0;
}

static int vcm_close(struct v4l2_subdev *sd, struct v4l2_subdev_fh *fh)
{
	struct phb110_vcm *v = sd_to_vcm(sd);

	mutex_lock(&v->lock);
	if (v->users && !--v->users)
		vcm_deactivate(v);
	mutex_unlock(&v->lock);
	return 0;
}

static const struct v4l2_subdev_internal_ops vcm_internal_ops = {
	.open = vcm_open,
	.close = vcm_close,
};
static const struct v4l2_subdev_ops vcm_ops = { };

static int vcm_probe(struct i2c_client *client)
{
	struct device *dev = &client->dev;
	const struct vcm_chip *chip = device_get_match_data(dev);
	struct phb110_vcm *v;
	int ret;

	if (!chip || (client->addr != chip->addr && client->addr != chip->alt_addr))
		return -EINVAL;
	v = devm_kzalloc(dev, sizeof(*v), GFP_KERNEL);
	if (!v)
		return -ENOMEM;
	v->client = client;
	v->chip = chip;
	mutex_init(&v->lock);

	v->cam_vio = devm_regulator_get_optional(dev, "cam_vio");
	if (IS_ERR(v->cam_vio))
		return dev_err_probe(dev, PTR_ERR(v->cam_vio), "missing cam_vio\n");
	v->cam_vaf = devm_regulator_get_optional(dev, "cam_vaf");
	if (IS_ERR(v->cam_vaf))
		return dev_err_probe(dev, PTR_ERR(v->cam_vaf), "missing cam_vaf\n");
	if (!v->cam_vio || !v->cam_vaf)
		return dev_err_probe(dev, -ENODEV, "cam_vio/cam_vaf required\n");
	v->cam_vaux = devm_regulator_get_optional(dev, "cam_vaux");
	if (IS_ERR(v->cam_vaux)) {
		if (PTR_ERR(v->cam_vaux) == -ENODEV)
			v->cam_vaux = NULL;
		else
			return dev_err_probe(dev, PTR_ERR(v->cam_vaux), "cam_vaux failed\n");
	}

	/* Defer I2C access until open() while the sensor rails keep CCI idle. */
	dev_info(dev, "%s registered at 0x%02x\n", chip->name, client->addr);

	v4l2_i2c_subdev_init(&v->sd, client, &vcm_ops);
	snprintf(v->sd.name, sizeof(v->sd.name), "%s %s", chip->name, dev_name(dev));
	v->sd.flags |= V4L2_SUBDEV_FL_HAS_DEVNODE;
	v->sd.internal_ops = &vcm_internal_ops;
	v->sd.entity.function = MEDIA_ENT_F_LENS;

	v4l2_ctrl_handler_init(&v->ctrls, 1);
	v->focus = v4l2_ctrl_new_std(&v->ctrls, &vcm_ctrl_ops,
				     V4L2_CID_FOCUS_ABSOLUTE,
				     0, PHB110_VCM_MAX_POS, 1, 0);
	ret = v->ctrls.error;
	if (ret)
		goto err_ctrl;
	v->focus->flags |= V4L2_CTRL_FLAG_EXECUTE_ON_WRITE;
	v->sd.ctrl_handler = &v->ctrls;

	ret = media_entity_pads_init(&v->sd.entity, 0, NULL);
	if (ret)
		goto err_ctrl;
	ret = v4l2_async_register_subdev(&v->sd);
	if (ret)
		goto err_media;
	return 0;

err_media:
	media_entity_cleanup(&v->sd.entity);
err_ctrl:
	v4l2_ctrl_handler_free(&v->ctrls);
	return ret;
}

static void vcm_remove(struct i2c_client *client)
{
	struct v4l2_subdev *sd = i2c_get_clientdata(client);
	struct phb110_vcm *v = sd_to_vcm(sd);

	v4l2_async_unregister_subdev(&v->sd);
	mutex_lock(&v->lock);
	vcm_deactivate(v);
	mutex_unlock(&v->lock);
	v4l2_ctrl_handler_free(&v->ctrls);
	media_entity_cleanup(&v->sd.entity);
}

static const struct of_device_id vcm_of_table[] = {
	{ .compatible = "asahi-kasei,ak7377", .data = &ak7377_chip },
	{ .compatible = "dongwoon,dw9800s", .data = &dw9800s_chip },
	{ }
};
MODULE_DEVICE_TABLE(of, vcm_of_table);

static struct i2c_driver phb110_vcm_driver = {
	.driver = {
		.name = "phb110-vcm",
		.of_match_table = vcm_of_table,
	},
	.probe = vcm_probe,
	.remove = vcm_remove,
};
module_i2c_driver(phb110_vcm_driver);

MODULE_DESCRIPTION("PHB110 rear camera VCM driver (AK7377 / DW9800S)");
MODULE_LICENSE("GPL");
