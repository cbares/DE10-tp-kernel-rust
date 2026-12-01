# Programmes de la carte, en Rust, compilés sur le PC (voir .cargo/config.toml).
PROGS := vfr_client key_client
OUT := target/armv7-unknown-linux-gnueabihf/release

all:
	cargo build --release --locked
	cp $(addprefix $(OUT)/,$(PROGS)) .
clean:
	cargo clean
	rm -f $(PROGS)

.PHONY: all clean
