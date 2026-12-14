// SPDX-License-Identifier: GPL-2.0-only
// Fault injection for the temporary PHB110 device-mode trial.
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>

#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
struct regmap {
	unsigned int reg[256];
	unsigned int reads, writes, fail_read, fail_write;
};

static int regmap_read(struct regmap *m, unsigned int reg, unsigned int *value)
{
	assert((reg >> 8) == 0xfd);
	if (++m->reads == m->fail_read)
		return -EIO;
	*value = m->reg[reg & 255];
	return 0;
}

static int regmap_update_bits(struct regmap *m, unsigned int reg, unsigned int mask,
			      unsigned int value)
{
	assert(reg == 0xfd51 || reg == 0xfd53 || reg == 0xfd54 ||
	       reg == 0xfd55 || reg == 0xfd57);
	unsigned int *v = &m->reg[reg & 255];
	*v = (*v & ~mask) | (value & mask);
	/* Even if the bus reported an error the write may have arrived. */
	return ++m->writes == m->fail_write ? -EIO : 0;
}

#include "phb110-usb-tune.h"

int main(void)
{
	const struct regmap initial = { .reg = {
		[8] = 128, [0x46] = 128, [0x50] = 0, 0xa8, 1, 1, 3, 3, 0, 5
	} };
	struct regmap m = initial;
	const unsigned int stock[] = {0, 0xac, 1, 6, 4, 2, 0, 6};

	assert(!phb110_apply(&m) && m.writes == 5);
	assert(!memcmp(&m.reg[0x50], stock, sizeof(stock)));
	assert(!phb110_restore(&m, ARRAY_SIZE(phb110_fields)));
	assert(!memcmp(m.reg, initial.reg, sizeof(m.reg)));
	for (int i = 1; i <= 14; i++) {
		m = initial;
		m.fail_read = i;
		assert(phb110_apply(&m) < 0);
		assert(!memcmp(m.reg, initial.reg, sizeof(m.reg)));
	}
	for (int i = 1; i <= 5; i++) {
		m = initial;
		m.fail_write = i;
		assert(phb110_apply(&m) < 0);
		assert(!memcmp(m.reg, initial.reg, sizeof(m.reg)));
	}
	m = initial;
	m.reg[0xe8] = 0x40;
	assert(phb110_apply(&m) == -ENODEV && !m.writes);
	m = initial;
	m.reg[0x57] = 0;
	assert(phb110_apply(&m) == -ESTALE && !m.writes);
	m = initial;
	assert(!phb110_apply(&m));
	m.reg[0x53] = 7;
	assert(phb110_restore(&m, 5) == -ESTALE && m.reg[0x53] == 7);
	assert(m.reg[0x51] == 0xa8);
	puts("PASS five fields, preserved bits, 19 bus faults, host and stale-value guards");
	return 0;
}
