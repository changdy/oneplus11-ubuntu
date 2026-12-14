/* SPDX-License-Identifier: GPL-2.0-only */
/* PHB110 22811, PM8550B SID 7. Only device-mode fields that differ from
 * public-cos15-831-dtbo-1.dtb. Never touch 0xfd52 or the supply controls.
 * Caller supplies regmap, serialization and a disconnected device.
 */
static const struct phb110_field {
	unsigned int reg, mask, baseline, stock;
} phb110_fields[] = {
	{ 0xfd51, 0x0f, 8, 12 }, /* IUSB2 */
	{ 0xfd53, 0x07, 1,  6 }, /* HSDISC */
	{ 0xfd54, 0x07, 3,  4 }, /* SQUELCH_U */
	{ 0xfd55, 0x03, 3,  2 }, /* USB2_SLEW */
	{ 0xfd57, 0x07, 5,  6 }, /* USB2_PREEM */
};

static int phb110_check(struct regmap *map, unsigned int reg, unsigned int mask,
			unsigned int expected)
{
	unsigned int val;
	int ret = regmap_read(map, reg, &val);

	if (ret)
		return ret;
	return (val & mask) == expected ? 0 : -EIO;
}

static int phb110_restore(struct regmap *map, unsigned int count)
{
	int err = 0;

	while (count) {
		const struct phb110_field *f = &phb110_fields[--count];
		unsigned int val;
		int ret = regmap_read(map, f->reg, &val);

		/* Do not overwrite a value subsequently set by a third party. */
		if (!ret && (val & f->mask) != f->baseline) {
			if ((val & f->mask) != f->stock)
				ret = -ESTALE;
			else
				ret = regmap_update_bits(map, f->reg, f->mask, f->baseline);
		}
		if (!ret)
			ret = phb110_check(map, f->reg, f->mask, f->baseline);
		if (ret && !err)
			err = ret;
	}
	return err;
}

static int phb110_apply(struct regmap *map)
{
	unsigned int i;
	int ret;

	if (phb110_check(map, 0xfd08, 0x80, 0x80) ||
	    phb110_check(map, 0xfd46, 0x80, 0x80) ||
	    phb110_check(map, 0xfde8, 0x40, 0) ||
	    phb110_check(map, 0xfded, 0x40, 0))
		return -ENODEV;
	for (i = 0; i < ARRAY_SIZE(phb110_fields); i++) {
		const struct phb110_field *f = &phb110_fields[i];

		if (phb110_check(map, f->reg, f->mask, f->baseline))
			return -ESTALE;
	}
	for (i = 0; i < ARRAY_SIZE(phb110_fields); i++) {
		const struct phb110_field *f = &phb110_fields[i];

		ret = regmap_update_bits(map, f->reg, f->mask, f->stock);
		if (!ret)
			ret = phb110_check(map, f->reg, f->mask, f->stock);
		if (ret)
			return phb110_restore(map, i + 1) ? -EUCLEAN : ret;
	}
	return 0;
}
