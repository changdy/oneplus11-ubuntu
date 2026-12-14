#include <linux/atomic.h>
#include <linux/input.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>

static struct platform_device *fixture_parent;
static struct input_dev *fixture_input;
static atomic_t plays = ATOMIC_INIT(0);
static atomic_t stops = ATOMIC_INIT(0);
static atomic_t erases = ATOMIC_INIT(0);

static int fixture_read_count(char *buffer, const struct kernel_param *param)
{
    return sysfs_emit(buffer, "%d\n", atomic_read(param->arg));
}

static const struct kernel_param_ops fixture_count_ops = {
    .get = fixture_read_count,
};

module_param_cb(plays, &fixture_count_ops, &plays, 0444);
module_param_cb(stops, &fixture_count_ops, &stops, 0444);
module_param_cb(erases, &fixture_count_ops, &erases, 0444);

static int fixture_upload(struct input_dev *input, struct ff_effect *effect,
                          struct ff_effect *old)
{
    if (effect->type != FF_PERIODIC || effect->u.periodic.waveform != FF_SINE)
        return -EINVAL;

    dev_info(input->dev.parent, "effect id=%d duration_ms=%u magnitude=%d waveform=sine\n",
             effect->id, effect->replay.length, effect->u.periodic.magnitude);
    return 0;
}

static int fixture_playback(struct input_dev *input, int id, int value)
{
    if (value)
        atomic_inc(&plays);
    else
        atomic_inc(&stops);
    dev_info(input->dev.parent, "playback id=%d value=%d\n", id, value);
    return 0;
}

static int fixture_erase(struct input_dev *input, int id)
{
    atomic_inc(&erases);
    dev_info(input->dev.parent, "erase id=%d\n", id);
    return 0;
}

static void fixture_set_gain(struct input_dev *input, u16 gain)
{
    dev_info(input->dev.parent, "gain value=%u\n", gain);
}

static int __init fixture_init(void)
{
    struct input_dev *input;
    int ret;

    if (!of_machine_is_compatible("linux,dummy-virt"))
        return -ENODEV;

    fixture_parent = platform_device_register_simple("salami-haptic-fixture", -1, NULL, 0);
    if (IS_ERR(fixture_parent))
        return PTR_ERR(fixture_parent);

    input = input_allocate_device();
    if (!input) {
        ret = -ENOMEM;
        goto unregister_parent;
    }
    input->dev.parent = &fixture_parent->dev;
    input->name = "qcom-spmi-haptics";
    input->id.bustype = BUS_HOST;
    input_set_capability(input, EV_FF, FF_CONSTANT);
    input_set_capability(input, EV_FF, FF_PERIODIC);
    input_set_capability(input, EV_FF, FF_CUSTOM);
    input_set_capability(input, EV_FF, FF_GAIN);
    ret = input_ff_create(input, 8);
    if (ret)
        goto free_input;

    input->ff->upload = fixture_upload;
    input->ff->playback = fixture_playback;
    input->ff->erase = fixture_erase;
    input->ff->set_gain = fixture_set_gain;
    ret = input_register_device(input);
    if (ret)
        goto free_input;

    fixture_input = input;
    return 0;

free_input:
    input_free_device(input);
unregister_parent:
    platform_device_unregister(fixture_parent);
    return ret;
}

static void __exit fixture_exit(void)
{
    input_unregister_device(fixture_input);
    platform_device_unregister(fixture_parent);
}

module_init(fixture_init);
module_exit(fixture_exit);
MODULE_DESCRIPTION("Salami vibration input fixture for ARM64 QEMU");
MODULE_LICENSE("GPL");
