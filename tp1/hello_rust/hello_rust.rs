// SPDX-License-Identifier: GPL-2.0
//! Module Rust minimal pour la DE10-Nano.

use kernel::prelude::*;

module! {
    type: HelloRust,
    name: "hello_rust",
    authors: ["ENSEA"],
    description: "Module Rust minimal",
    license: "GPL",
}

struct HelloRust;

impl kernel::Module for HelloRust {
    fn init(_module: &'static ThisModule) -> Result<Self> {
        pr_info!("Bonjour depuis Rust\n");
        Ok(HelloRust)
    }
}

impl Drop for HelloRust {
    fn drop(&mut self) {
        pr_info!("Au revoir\n");
    }
}