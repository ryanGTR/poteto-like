# Out-of-tree kernel module build.
# A .ko only loads on the exact kernel it was built against.

KDIR ?= /lib/modules/$(shell uname -r)/build
PWD  := $(CURDIR)

obj-m += hello.o

.PHONY: all clean

all:
	$(MAKE) -C $(KDIR) M=$(PWD) modules

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean
