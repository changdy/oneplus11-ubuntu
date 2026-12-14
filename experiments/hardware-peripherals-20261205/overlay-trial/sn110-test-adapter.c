#include <linux/atomic.h>
#include <linux/gpio/driver.h>
#include <linux/gpio/machine.h>
#include <linux/i2c.h>
#include <linux/irq.h>
#include <linux/irqdesc.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/workqueue.h>

#define TEST_BUS 42
#define TEST_ADDR 0x28

static struct delayed_work test_irq_work;
static struct i2c_client *test_client;
static int test_irq;
static atomic_t attempts = ATOMIC_INIT(0);
static atomic_t empty_reads = ATOMIC_INIT(0);
static atomic_t reset_responses = ATOMIC_INIT(0);
static atomic_t ndef_reads = ATOMIC_INIT(0);
static bool ven;
static bool fwdl;
static bool tag_present;
module_param(tag_present, bool, 0644);
static const u8 *reply;
static size_t reply_size;
static const u8 *followup;
static size_t followup_size;
static u16 selected_file;
static bool selected_app;
static u8 data_reply[3 + 64 + 2];

/* Responses from the kernel's NCI 1.0 virtual controller selftest. */
static const u8 reset_reply[] = {0x40, 0x00, 0x03, 0x00, 0x10, 0x01};
static const u8 init_reply[] = {0x40, 0x01, 0x14, 0x00, 0x02, 0x0e, 0x02,
	0x00, 0x03, 0x01, 0x02, 0x03, 0x02, 0xc8, 0x00, 0xff, 0x10, 0x00,
	0x0e, 0x12, 0x00, 0x00, 0x04};
static const u8 config_reply[] = {0x40, 0x02, 0x02, 0x00, 0x00};
static const u8 map_reply[] = {0x41, 0x00, 0x01, 0x00};
static const u8 discovery_reply[] = {0x41, 0x03, 0x01, 0x00};
static const u8 deactivate_reply[] = {0x41, 0x06, 0x01, 0x00};
static const u8 deactivate_notice[] = {0x61, 0x06, 0x02, 0x00, 0x00};
static const u8 activate_notice[] = {0x61, 0x05, 0x1d, 0x01, 0x02, 0x04, 0x00,
	0xff, 0xff, 0x0c, 0x44, 0x03, 0x07, 0x04, 0x62, 0x26, 0x11, 0x80, 0x1d,
	0x80, 0x01, 0x20, 0x00, 0x00, 0x00, 0x06, 0x05, 0x75, 0x77, 0x81, 0x02, 0x80};

/* Type 4 read-only text tag on connection zero. */
static const u8 ndef_app[] = {0xd2, 0x76, 0x00, 0x00, 0x85, 0x01, 0x01};
static const u8 capability_container[] = {0x00, 0x0f, 0x20, 0x00, 0x40, 0x00, 0x34,
	0x04, 0x06, 0xe1, 0x04, 0x00, 0x40, 0x00, 0xff};
static const u8 ndef_file[64] = "\x00\x16\xd1\x01\x12\x54\x02" "enSalami NFC test";

static void clear_tag_selection(void)
{
	selected_app = false;
	selected_file = 0;
}

static u16 tag_select(const u8 *apdu, size_t len)
{
	u16 file_id;

	if ((len == 12 || len == 13) && apdu[2] == 0x04 &&
	    apdu[4] == sizeof(ndef_app) && !memcmp(apdu + 5, ndef_app, sizeof(ndef_app))) {
		selected_app = true;
		selected_file = 0;
		return 0x9000;
	}
	if (!selected_app || len != 7 || apdu[2] != 0 || apdu[4] != 2)
		return 0x6a82;
	file_id = apdu[5] << 8 | apdu[6];
	if (file_id != 0xe103 && file_id != 0xe104)
		return 0x6a82;
	selected_file = file_id;
	return 0x9000;
}

static u16 tag_read(const u8 *apdu, size_t len, size_t *bytes)
{
	const u8 *file = capability_container;
	size_t file_size = sizeof(capability_container);
	unsigned int offset;

	if (len != 5)
		return 0x6700;
	if (!selected_file)
		return 0x6986;
	if (selected_file == 0xe104) {
		file = ndef_file;
		file_size = sizeof(ndef_file);
	}
	offset = apdu[2] << 8 | apdu[3];
	if (offset > file_size || apdu[4] > file_size - offset)
		return 0x6b00;
	*bytes = apdu[4];
	memcpy(data_reply + 3, file + offset, *bytes);
	if (selected_file == 0xe104 && offset >= 2 && *bytes)
		atomic_inc(&ndef_reads);
	return 0x9000;
}

static int queue_tag_reply(const struct i2c_msg *msg)
{
	const u8 *apdu = msg->buf + 3;
	size_t len = msg->len - 3;
	size_t bytes = 0;
	u16 status = 0x6d00;

	if (!READ_ONCE(tag_present) || len < 4 || len != msg->buf[2])
		return -EINVAL;
	if (apdu[0] == 0 && apdu[1] == 0xa4)
		status = tag_select(apdu, len);
	if (apdu[0] == 0 && apdu[1] == 0xb0)
		status = tag_read(apdu, len, &bytes);
	data_reply[2] = bytes + 2;
	data_reply[3 + bytes] = status >> 8;
	data_reply[4 + bytes] = status;
	reply = data_reply;
	reply_size = 5 + bytes;
	return 0;
}

static void test_irq_dispatch(struct work_struct *work)
{
	struct irq_data *irq_data = irq_get_irq_data(test_irq);

	if (!irqd_irq_disabled(irq_data))
		generic_handle_irq_safe(test_irq);
	if (atomic_dec_if_positive(&attempts) > 0)
		schedule_delayed_work(&test_irq_work, msecs_to_jiffies(8));
}

static void test_irq_nop(struct irq_data *irq_data)
{
}

static int test_irq_set_type(struct irq_data *irq_data, unsigned int type)
{
	return type == IRQ_TYPE_LEVEL_HIGH ? 0 : -EINVAL;
}

static struct irq_chip test_irq_chip = {
	.name = "salami-sn110-fixture",
	.irq_mask = test_irq_nop,
	.irq_unmask = test_irq_nop,
	.irq_set_type = test_irq_set_type,
};

static int test_gpio_get(struct gpio_chip *chip, unsigned int offset)
{
	return offset ? READ_ONCE(fwdl) : READ_ONCE(ven);
}

static int test_gpio_set(struct gpio_chip *chip, unsigned int offset, int value)
{
	if (offset)
		WRITE_ONCE(fwdl, value);
	else
		WRITE_ONCE(ven, value);
	return 0;
}

static struct gpio_chip test_gpio_chip = {
	.label = "salami-sn110-fixture",
	.owner = THIS_MODULE,
	.base = -1,
	.ngpio = 2,
	.get = test_gpio_get,
	.set = test_gpio_set,
	.direction_output = test_gpio_set,
};

static struct gpiod_lookup_table test_gpio_lookup = {
	.dev_id = "42-0028",
	.table = {
		GPIO_LOOKUP("salami-sn110-fixture", 0, "enable", GPIO_ACTIVE_HIGH),
		GPIO_LOOKUP("salami-sn110-fixture", 1, "firmware", GPIO_ACTIVE_HIGH),
		{ }
	},
};

static int test_transfer(struct i2c_adapter *adapter, struct i2c_msg *msg, int count)
{
	if (count != 1 || msg->addr != TEST_ADDR)
		return -EOPNOTSUPP;
	if (!READ_ONCE(ven) || READ_ONCE(fwdl))
		return -EHOSTDOWN;

	if (msg->flags & I2C_M_RD) {
		if (!reply_size) {
			atomic_inc(&empty_reads);
			return -ENXIO;
		}
		if (msg->len > reply_size)
			return -EINVAL;
		memcpy(msg->buf, reply, msg->len);
		reply += msg->len;
		reply_size -= msg->len;
		if (!reply_size && reply == reset_reply + sizeof(reset_reply))
			atomic_inc(&reset_responses);
		if (!reply_size && followup_size) {
			reply = followup;
			reply_size = followup_size;
			followup_size = 0;
			schedule_delayed_work(&test_irq_work, msecs_to_jiffies(50));
		}
		return 1;
	}

	if (msg->len < 3 || reply_size)
		return -EINVAL;

	switch (msg->buf[0] << 8 | msg->buf[1]) {
	case 0x0000:
		if (queue_tag_reply(msg))
			return -EINVAL;
		break;
	case 0x2000:
		clear_tag_selection();
		reply = reset_reply;
		reply_size = sizeof(reset_reply);
		break;
	case 0x2001:
		reply = init_reply;
		reply_size = sizeof(init_reply);
		break;
	case 0x2002:
		reply = config_reply;
		reply_size = sizeof(config_reply);
		break;
	case 0x2100:
		reply = map_reply;
		reply_size = sizeof(map_reply);
		break;
	case 0x2103:
		clear_tag_selection();
		reply = discovery_reply;
		reply_size = sizeof(discovery_reply);
		if (READ_ONCE(tag_present)) {
			followup = activate_notice;
			followup_size = sizeof(activate_notice);
		}
		break;
	case 0x2106:
		clear_tag_selection();
		reply = deactivate_reply;
		reply_size = sizeof(deactivate_reply);
		if (READ_ONCE(tag_present)) {
			followup = deactivate_notice;
			followup_size = sizeof(deactivate_notice);
		}
		break;
	default:
		dev_err(&adapter->dev, "Unexpected NCI command %02x/%02x\n", msg->buf[0], msg->buf[1]);
		return -EOPNOTSUPP;
	}

	schedule_delayed_work(&test_irq_work, msecs_to_jiffies(2));
	return 1;
}

static u32 test_functionality(struct i2c_adapter *adapter)
{
	return I2C_FUNC_I2C;
}

static const struct i2c_algorithm test_algorithm = {
	.xfer = test_transfer,
	.functionality = test_functionality,
};

static struct i2c_adapter test_adapter = {
	.owner = THIS_MODULE,
	.algo = &test_algorithm,
	.nr = TEST_BUS,
	.name = "salami-sn110-fixture",
};

static int inject_set(const char *value, const struct kernel_param *param)
{
	unsigned int count;
	int ret = kstrtouint(value, 0, &count);

	if (ret)
		return ret;
	if (!count || count > 16)
		return -EINVAL;
	atomic_set(&attempts, count);
	schedule_delayed_work(&test_irq_work, 0);
	return 0;
}

static int status_get(char *buffer, const struct kernel_param *param)
{
	return sysfs_emit(buffer, "%u %u %d %d\n", READ_ONCE(ven),
			  irqd_irq_disabled(irq_get_irq_data(test_irq)),
			  atomic_read(&empty_reads), atomic_read(&reset_responses));
}

static const struct kernel_param_ops inject_ops = { .set = inject_set };
static const struct kernel_param_ops status_ops = { .get = status_get };
static int ndef_reads_get(char *buffer, const struct kernel_param *param)
{
	return sysfs_emit(buffer, "%d\n", atomic_read(&ndef_reads));
}
static const struct kernel_param_ops ndef_reads_ops = { .get = ndef_reads_get };
module_param_cb(inject_empty, &inject_ops, NULL, 0200);
module_param_cb(status, &status_ops, NULL, 0444);
module_param_cb(ndef_reads, &ndef_reads_ops, NULL, 0444);

static int __init test_init(void)
{
	struct i2c_board_info board = { I2C_BOARD_INFO("nxp-nci_i2c", TEST_ADDR) };
	int ret;

	if (!of_machine_is_compatible("linux,dummy-virt"))
		return -ENODEV;
	INIT_DELAYED_WORK(&test_irq_work, test_irq_dispatch);
	test_irq = irq_alloc_descs(-1, 1, 1, 0);
	if (test_irq < 0)
		return test_irq;
	irq_set_chip_and_handler(test_irq, &test_irq_chip, handle_level_irq);
	irq_clear_status_flags(test_irq, IRQ_NOREQUEST);
	ret = irq_set_irq_type(test_irq, IRQ_TYPE_LEVEL_HIGH);
	if (ret)
		goto free_irq;
	ret = gpiochip_add_data(&test_gpio_chip, NULL);
	if (ret)
		goto free_irq;
	gpiod_add_lookup_table(&test_gpio_lookup);
	ret = i2c_add_numbered_adapter(&test_adapter);
	if (ret)
		goto remove_gpio;
	board.irq = test_irq;
	test_client = i2c_new_client_device(&test_adapter, &board);
	if (!IS_ERR(test_client))
		return 0;
	ret = PTR_ERR(test_client);
	i2c_del_adapter(&test_adapter);
remove_gpio:
	gpiod_remove_lookup_table(&test_gpio_lookup);
	gpiochip_remove(&test_gpio_chip);
free_irq:
	irq_free_descs(test_irq, 1);
	return ret;
}

static void __exit test_exit(void)
{
	i2c_unregister_device(test_client);
	cancel_delayed_work_sync(&test_irq_work);
	i2c_del_adapter(&test_adapter);
	gpiod_remove_lookup_table(&test_gpio_lookup);
	gpiochip_remove(&test_gpio_chip);
	irq_free_descs(test_irq, 1);
}

module_init(test_init);
module_exit(test_exit);
MODULE_DESCRIPTION("Virtual I2C and IRQ regression fixture for the Salami SN110T transport");
MODULE_LICENSE("GPL");
