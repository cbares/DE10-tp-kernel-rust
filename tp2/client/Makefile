# Programme de la carte, compilé sur le PC. -static : indépendant de la libc de la carte.
CROSS_COMPILE ?= arm-linux-gnueabihf-
PROGS := vfr_client key_client
CFLAGS := -O2 -Wall -Wextra -static

all: $(PROGS)
%: %.c
	$(CROSS_COMPILE)gcc $(CFLAGS) -o $@ $<
clean:
	rm -f $(PROGS)

.PHONY: all clean
