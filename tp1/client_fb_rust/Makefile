# Programme de la carte, en Rust, compilé sur le PC (voir .cargo/config.toml).
PROGS := fb_client
OUT := target/armv7-unknown-linux-gnueabihf/release

all:
	cargo build --release --locked
	cp $(addprefix $(OUT)/,$(PROGS)) .
clean:
	cargo clean
	rm -f $(PROGS)

.PHONY: all clean
