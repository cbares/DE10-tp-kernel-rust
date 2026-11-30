# Compilation croisée sur le PC, après « source env.sh » à la racine du dépôt.
obj-m := vfr_flip.o
KDIR ?= $(CURDIR)/../../emb/linux-socfpga

all:
	$(MAKE) -C $(KDIR) M=$(CURDIR) modules
clean:
	$(MAKE) -C $(KDIR) M=$(CURDIR) clean

.PHONY: all clean
