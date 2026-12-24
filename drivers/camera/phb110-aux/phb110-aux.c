// SPDX-License-Identifier: GPL-2.0-only
/* PHB110 RAM bring-up only. One fixed RAW10 mode per verified .831 module. */
#include <linux/clk.h>
#include <linux/delay.h>
#include <linux/gpio/consumer.h>
#include <linux/i2c.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/regulator/consumer.h>
#include <media/v4l2-cci.h>
#include <media/v4l2-ctrls.h>
#include <media/v4l2-device.h>
#include <media/v4l2-fwnode.h>

struct setting { u16 addr, value, delay_us; };
struct step { u8 type, value, delay_ms; };
#include "phb110-modes.h"

struct profile {
	const char *name;
	u16 addr, chip, width, height, hts, vts;
	int gain_min, gain_max;
	u32 code, rate;
	s64 freq;
	bool samsung, cphy;
	const struct setting *init, *mode;
	const struct step *up, *down;
	unsigned int ninit, nmode, nup, ndown;
};

#define TABLES(s) .name = #s, .init = s##_init, .mode = s##_mode, \
	.ninit = ARRAY_SIZE(s##_init), .nmode = ARRAY_SIZE(s##_mode), \
	.up = s##_up, .down = s##_down, .nup = ARRAY_SIZE(s##_up), .ndown = ARRAY_SIZE(s##_down)
static const struct profile front = {
	TABLES(s5k3p9), .addr = 0x10, .chip = 0x3109, .samsung = true,
	.width = 2304, .height = 1728, .hts = 6144, .vts = 3008,
	.gain_min = 32, .gain_max = 512,
	.code = MEDIA_BUS_FMT_SGRBG10_1X10, .freq = 563200000, .rate = 559542857,
};
static const struct profile wide = {
	TABLES(imx581), .addr = 0x1a, .chip = 0x0581, .cphy = true,
	.width = 4000, .height = 3000, .hts = 7872, .vts = 3706,
	/* Verified 10-bit 1024/(1024-reg) curve: 16x ceiling is 960. */
	.gain_min = 0, .gain_max = 960,
	.code = MEDIA_BUS_FMT_SRGGB10_1X10, .freq = 421200000, .rate = 875520000,
};
static const struct profile tele = {
	TABLES(imx709), .addr = 0x1a, .chip = 0x0709,
	.width = 3136, .height = 2352, .hts = 11760, .vts = 2432,
	/* Verified 14-bit 16384/(16384-reg) curve: 16x ceiling is 15360. */
	.gain_min = 0, .gain_max = 15360,
	.code = MEDIA_BUS_FMT_SRGGB10_1X10, .freq = 379800000, .rate = 860160000,
};

static const char * const rails[] = {
	[1] = "cam_vana", [2] = "cam_vdig", [3] = "cam_vio",
	[4] = "cam_vaf", [6] = "cam_v_custom1",
};

struct aux_camera {
	struct v4l2_subdev sd;
	struct v4l2_ctrl_handler ctrls;
	struct media_pad pad;
	struct device *dev;
	const struct profile *p;
	struct gpio_desc *reset;
	struct clk *mclk;
	struct regulator *rail[ARRAY_SIZE(rails)];
	struct regmap *map;
	unsigned long enabled;
	bool running;
};
#define camera(sdptr) container_of(sdptr, struct aux_camera, sd)

/* The serialized regulator value can be zero even on power-up. Use the
 * sequence direction to enable/disable each supply. Reset is active low.
 */
static void aux_off(struct aux_camera *c)
{
	unsigned int i;

	c->running = false;
	for (i = 0; i < c->p->ndown; i++) {
		const struct step *s = &c->p->down[i];

		if (s->type == 8) {
			gpiod_set_value_cansleep(c->reset, 1);
		} else if (c->enabled & BIT(s->type)) {
			if (s->type == 0)
				clk_disable_unprepare(c->mclk);
			else
				regulator_disable(c->rail[s->type]);
			c->enabled &= ~BIT(s->type);
		}
		if (s->delay_ms)
			fsleep(s->delay_ms * 1000);
	}
}

static int aux_on(struct aux_camera *c)
{
	unsigned int i;
	int ret;

	if (c->enabled)
		return -EBUSY;
	for (i = 0; i < c->p->nup; i++) {
		const struct step *s = &c->p->up[i];

		if (s->type == 8) {
			gpiod_set_value_cansleep(c->reset, !s->value);
		} else {
			ret = s->type ? regulator_enable(c->rail[s->type]) :
					clk_prepare_enable(c->mclk);
			if (ret) {
				aux_off(c);
				return ret;
			}
			c->enabled |= BIT(s->type);
		}
		if (s->delay_ms)
			fsleep(s->delay_ms * 1000);
	}
	msleep(12);
	return 0;
}

static int identify(struct aux_camera *c)
{
	u64 id;
	int ret = cci_read(c->map, CCI_REG16(c->p->samsung ? 0 : 0x16), &id, NULL);

	if (ret)
		return ret;
	dev_info(c->dev, "%s chip ID 0x%04llx\n", c->p->name, id);
	return id == c->p->chip ? 0 : -ENODEV;
}

static int apply_settings(struct aux_camera *c, const struct setting *list, unsigned int count)
{
	for (unsigned int i = 0; i < count; i++) {
		u32 reg = c->p->samsung ? CCI_REG16(list[i].addr) : CCI_REG8(list[i].addr);
		int ret = cci_write(c->map, reg, list[i].value, NULL);

		if (ret)
			return ret;
		if (list[i].delay_us)
			fsleep(list[i].delay_us);
	}
	return 0;
}

static int aux_ctrl(struct v4l2_ctrl *ctrl)
{
	struct aux_camera *c = container_of(ctrl->handler, struct aux_camera, ctrls);

	if (!c->running)
		return 0;
	switch (ctrl->id) {
	case V4L2_CID_EXPOSURE:
		return cci_write(c->map, CCI_REG16(0x0202), ctrl->val, NULL);
	case V4L2_CID_ANALOGUE_GAIN:
		return cci_write(c->map, CCI_REG16(0x0204), ctrl->val, NULL);
	default:
		return -EINVAL;
	}
}

static const struct v4l2_ctrl_ops ctrl_ops = { .s_ctrl = aux_ctrl };

static int aux_start(struct v4l2_subdev *sd, struct v4l2_subdev_state *state,
		     u32 pad, u64 mask)
{
	struct aux_camera *c = camera(sd);
	const struct profile *p = c->p;
	int ret = aux_on(c);

	if (ret)
		return ret;
	ret = identify(c);
	if (!ret)
		ret = apply_settings(c, p->init, p->ninit);
	if (!ret)
		ret = apply_settings(c, p->mode, p->nmode);
	if (!ret) {
		c->running = true;
		ret = __v4l2_ctrl_handler_setup(&c->ctrls);
	}
	if (!ret) {
		fsleep(8000);
		ret = p->samsung ? cci_write(c->map, CCI_REG16(0x0100), 0x100, NULL) :
				   cci_write(c->map, CCI_REG8(0x0100), 1, NULL);
	}
	if (ret) {
		dev_err(c->dev, "%s stream failed %d\n", p->name, ret);
		aux_off(c);
	}
	return ret;
}

static int aux_stop(struct v4l2_subdev *sd, struct v4l2_subdev_state *state,
		    u32 pad, u64 mask)
{
	struct aux_camera *c = camera(sd);
	int ret = cci_write(c->map, c->p->samsung ? CCI_REG16(0x0100) :
			    CCI_REG8(0x0100), 0, NULL);

	msleep(40);
	aux_off(c);
	dev_info(c->dev, "%s stop=%d rails=%lx\n", c->p->name, ret, c->enabled);
	return ret;
}

static int aux_init_state(struct v4l2_subdev *sd, struct v4l2_subdev_state *state)
{
	const struct profile *p = camera(sd)->p;
	struct v4l2_mbus_framefmt *fmt = v4l2_subdev_state_get_format(state, 0);

	*fmt = (struct v4l2_mbus_framefmt) {
		.width = p->width, .height = p->height, .code = p->code,
		.field = V4L2_FIELD_NONE, .colorspace = V4L2_COLORSPACE_RAW,
		.xfer_func = V4L2_XFER_FUNC_NONE, .quantization = V4L2_QUANTIZATION_FULL_RANGE,
	};
	return 0;
}

static int aux_enum_mbus_code(struct v4l2_subdev *sd,
			      struct v4l2_subdev_state *state,
			      struct v4l2_subdev_mbus_code_enum *code)
{
	if (code->index)
		return -EINVAL;
	code->code = camera(sd)->p->code;
	return 0;
}

static int aux_enum_frame_size(struct v4l2_subdev *sd,
			       struct v4l2_subdev_state *state,
			       struct v4l2_subdev_frame_size_enum *fse)
{
	const struct profile *p = camera(sd)->p;

	if (fse->index || fse->code != p->code)
		return -EINVAL;
	fse->min_width = fse->max_width = p->width;
	fse->min_height = fse->max_height = p->height;
	return 0;
}

static int aux_get_selection(struct v4l2_subdev *sd,
			     struct v4l2_subdev_state *state,
			     struct v4l2_subdev_selection *sel)
{
	const struct profile *p = camera(sd)->p;

	switch (sel->target) {
	case V4L2_SEL_TGT_CROP:
	case V4L2_SEL_TGT_CROP_DEFAULT:
	case V4L2_SEL_TGT_CROP_BOUNDS:
	case V4L2_SEL_TGT_NATIVE_SIZE:
		sel->r.left = 0;
		sel->r.top = 0;
		sel->r.width = p->width;
		sel->r.height = p->height;
		return 0;
	default:
		return -EINVAL;
	}
}

static const struct v4l2_subdev_internal_ops internal_ops = { .init_state = aux_init_state };
static const struct v4l2_subdev_pad_ops pad_ops = {
	.get_fmt = v4l2_subdev_get_fmt,
	.set_fmt = v4l2_subdev_get_fmt,
	.enum_mbus_code = aux_enum_mbus_code,
	.enum_frame_size = aux_enum_frame_size,
	.get_selection = aux_get_selection,
	.enable_streams = aux_start,
	.disable_streams = aux_stop,
};
static const struct v4l2_subdev_video_ops video_ops = { .s_stream = v4l2_subdev_s_stream_helper };
static const struct v4l2_subdev_ops ops = { .pad = &pad_ops, .video = &video_ops };
static const struct media_entity_operations entity_ops = { .link_validate = v4l2_subdev_link_validate };

static int validate_endpoint(struct device *dev, const struct profile *p)
{
	struct v4l2_fwnode_endpoint ep = {
		.bus_type = p->cphy ? V4L2_MBUS_CSI2_CPHY : V4L2_MBUS_CSI2_DPHY,
	};
	struct fwnode_handle *f = fwnode_graph_get_next_endpoint(dev_fwnode(dev), NULL);
	int ret;

	if (!f)
		return -EINVAL;
	ret = v4l2_fwnode_endpoint_alloc_parse(f, &ep);
	fwnode_handle_put(f);
	if (ret)
		return ret;
	if (ep.bus.mipi_csi2.num_data_lanes != (p->cphy ? 3 : 4) ||
	    ep.nr_of_link_frequencies != 1 || ep.link_frequencies[0] != p->freq)
		ret = -EINVAL;
	v4l2_fwnode_endpoint_free(&ep);
	return ret;
}

static int aux_probe(struct i2c_client *client)
{
	struct device *dev = &client->dev;
	const struct profile *p = device_get_match_data(dev);
	struct aux_camera *c;
	struct v4l2_ctrl *freq, *exposure, *gain, *hblank, *vblank;
	struct v4l2_fwnode_device_properties props;
	int ret;

	if (!p || p->addr != client->addr)
		return -EINVAL;
	ret = validate_endpoint(dev, p);
	if (ret)
		return dev_err_probe(dev, ret, "invalid auxiliary camera endpoint\n");
	c = devm_kzalloc(dev, sizeof(*c), GFP_KERNEL);
	if (!c)
		return -ENOMEM;
	c->dev = dev;
	c->p = p;
	c->map = devm_cci_regmap_init_i2c(client, 16);
	if (IS_ERR(c->map))
		return PTR_ERR(c->map);
	c->mclk = devm_v4l2_sensor_clk_get(dev, NULL);
	if (IS_ERR(c->mclk))
		return dev_err_probe(dev, PTR_ERR(c->mclk), "MCLK\n");
	if (clk_get_rate(c->mclk) != 19200000)
		return -EINVAL;
	c->reset = devm_gpiod_get_optional(dev, "reset", GPIOD_OUT_HIGH);
	if (IS_ERR(c->reset))
		return dev_err_probe(dev, PTR_ERR(c->reset), "reset\n");
	if (!c->reset && !of_machine_is_compatible("linux,dummy-virt"))
		return -ENODEV;
	for (unsigned int i = 0; i < p->nup; i++) {
		unsigned int type = p->up[i].type;

		if (!type || type == 8)
			continue;
		if (type >= ARRAY_SIZE(rails) || !rails[type] || c->rail[type])
			return -EINVAL;
		c->rail[type] = devm_regulator_get_optional(dev, rails[type]);
		if (IS_ERR(c->rail[type]))
			return dev_err_probe(dev, PTR_ERR(c->rail[type]), "missing %s\n", rails[type]);
	}

	ret = aux_on(c);
	if (ret)
		return dev_err_probe(dev, ret, "power sequence\n");
	ret = identify(c);
	aux_off(c);
	if (ret)
		return dev_err_probe(dev, ret, "%s identification\n", p->name);

	v4l2_i2c_subdev_init(&c->sd, client, &ops);
	snprintf(c->sd.name, sizeof(c->sd.name), "%s %s", p->name, dev_name(dev));
	v4l2_ctrl_handler_init(&c->ctrls, 8);
	v4l2_ctrl_new_std(&c->ctrls, NULL, V4L2_CID_PIXEL_RATE, p->rate, p->rate, 1, p->rate);
	freq = v4l2_ctrl_new_int_menu(&c->ctrls, NULL, V4L2_CID_LINK_FREQ, 0, 0, &p->freq);
	if (freq)
		freq->flags |= V4L2_CTRL_FLAG_READ_ONLY;
	hblank = v4l2_ctrl_new_std(&c->ctrls, NULL, V4L2_CID_HBLANK,
				   p->hts - p->width, p->hts - p->width, 1, p->hts - p->width);
	if (hblank)
		hblank->flags |= V4L2_CTRL_FLAG_READ_ONLY;
	vblank = v4l2_ctrl_new_std(&c->ctrls, NULL, V4L2_CID_VBLANK,
				   p->vts - p->height, p->vts - p->height, 1, p->vts - p->height);
	if (vblank)
		vblank->flags |= V4L2_CTRL_FLAG_READ_ONLY;
	exposure = v4l2_ctrl_new_std(&c->ctrls, &ctrl_ops, V4L2_CID_EXPOSURE,
				     100, p->vts - 64, 2, 100);
	gain = v4l2_ctrl_new_std(&c->ctrls, &ctrl_ops, V4L2_CID_ANALOGUE_GAIN,
				 p->gain_min, p->gain_max, 1, p->gain_min);
	ret = v4l2_fwnode_device_parse(dev, &props);
	if (ret)
		goto free;
	ret = v4l2_ctrl_new_fwnode_properties(&c->ctrls, &ctrl_ops, &props);
	if (ret)
		goto free;
	ret = c->ctrls.error;
	if (ret)
		goto free;
	/* A timed-out transfer can still have reached the sensor. A request
	 * to restore the last cached value must send a fresh transaction.
	 */
	exposure->flags |= V4L2_CTRL_FLAG_EXECUTE_ON_WRITE;
	gain->flags |= V4L2_CTRL_FLAG_EXECUTE_ON_WRITE;
	c->sd.ctrl_handler = &c->ctrls;
	c->sd.state_lock = c->ctrls.lock;
	c->sd.internal_ops = &internal_ops;
	c->sd.flags |= V4L2_SUBDEV_FL_HAS_DEVNODE;
	c->sd.entity.function = MEDIA_ENT_F_CAM_SENSOR;
	c->sd.entity.ops = &entity_ops;
	c->pad.flags = MEDIA_PAD_FL_SOURCE;
	ret = media_entity_pads_init(&c->sd.entity, 1, &c->pad);
	if (ret)
		goto free;
	ret = v4l2_subdev_init_finalize(&c->sd);
	if (ret)
		goto clean;
	ret = v4l2_async_register_subdev_sensor(&c->sd);
	if (!ret)
		return 0;
	v4l2_subdev_cleanup(&c->sd);
clean:
	media_entity_cleanup(&c->sd.entity);
free:
	v4l2_ctrl_handler_free(&c->ctrls);
	return ret;
}

static void aux_remove(struct i2c_client *client)
{
	struct v4l2_subdev *sd = i2c_get_clientdata(client);
	struct aux_camera *c = camera(sd);

	v4l2_async_unregister_subdev(sd);
	if (c->enabled)
		aux_off(c);
	v4l2_subdev_cleanup(sd);
	media_entity_cleanup(&sd->entity);
	v4l2_ctrl_handler_free(&c->ctrls);
}

static const struct of_device_id aux_match[] = {
	{ .compatible = "samsung,s5k3p9", .data = &front },
	{ .compatible = "sony,imx581", .data = &wide },
	{ .compatible = "sony,imx709", .data = &tele },
	{}
};
MODULE_DEVICE_TABLE(of, aux_match);

static struct i2c_driver aux_driver = {
	.driver = { .name = "phb110-aux", .of_match_table = aux_match },
	.probe = aux_probe,
	.remove = aux_remove,
};
module_i2c_driver(aux_driver);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("PHB110 isolated auxiliary sensor tests");
