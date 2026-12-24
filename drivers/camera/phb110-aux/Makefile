# SPDX-License-Identifier: GPL-2.0-only
KDIR ?= /lib/modules/$(shell uname -r)/build
O ?=
ARCH ?= arm64
CROSS_COMPILE ?= aarch64-linux-gnu-
M := $(CURDIR)

KMAKE_ARGS := -C $(KDIR) ARCH=$(ARCH) CROSS_COMPILE=$(CROSS_COMPILE) LOCALVERSION= M=$(M)
ifneq ($(strip $(O)),)
KMAKE_ARGS += O=$(O)
endif

.PHONY: modules clean
modules:
	@test -f phb110-modes.h || { echo "Missing phb110-modes.h: run modes.py with SALAMI_CAMERA_ODM_DIR first." >&2; exit 2; }
	$(MAKE) $(KMAKE_ARGS) modules

clean:
	$(MAKE) $(KMAKE_ARGS) clean
