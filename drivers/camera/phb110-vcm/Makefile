KDIR ?= /lib/modules/$(shell uname -r)/build
O ?= $(KDIR)

modules:
	$(MAKE) -C $(KDIR) O=$(O) ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= M=$(CURDIR) modules

clean:
	$(MAKE) -C $(KDIR) O=$(O) ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LOCALVERSION= M=$(CURDIR) clean
