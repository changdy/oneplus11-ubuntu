// SPDX-License-Identifier: GPL-2.0-only
#include <linux/fs.h>
#include <linux/miscdevice.h>
#include <linux/module.h>
#include <linux/of.h>

static int fixture_open(struct inode *inode, struct file *file)
{
	return -ENODEV;
}

static const struct file_operations fixture_ops = {
	.owner = THIS_MODULE,
	.open = fixture_open,
};

static struct miscdevice fixture_device = {
	.minor = MISC_DYNAMIC_MINOR,
	.name = "fastrpc-adsp",
	.fops = &fixture_ops,
};

static int __init fixture_init(void)
{
	if (!of_machine_is_compatible("linux,dummy-virt"))
		return -ENODEV;
	return misc_register(&fixture_device);
}

static void __exit fixture_exit(void)
{
	misc_deregister(&fixture_device);
}
module_init(fixture_init);
module_exit(fixture_exit);
MODULE_DESCRIPTION("QEMU-only FastRPC udev enumeration fixture");
MODULE_LICENSE("GPL");
