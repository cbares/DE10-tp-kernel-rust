// SPDX-License-Identifier: GPL-2.0
//! Pilote minimal du PIO des LED (design ControlPanel).
//!
//! insmod leds.ko motif=0x55 : affiche le motif sur les 8 LED ; rmmod les éteint.
//!
//! Le noyau utilise déjà ce PIO (gpio-leds et altera_gpio) : il faut d'abord les détacher,
//! voir le sujet.

use kernel::{
    device::{Bound, Core, Device},
    devres::Devres,
    io::{mem::IoMem, Io},
    of, platform,
    prelude::*,
};

/// Registres du PIO (offsets en octets). Un bit par LED, 1 = allumée.
mod regs {
    pub(super) const SIZE: usize = 0x10;
    pub(super) const DATA: usize = 0x00;
}

type Regs = IoMem<{ regs::SIZE }>;

#[pin_data]
struct LedsDriver {
    #[pin]
    regs: Devres<Regs>,
}

// Le pilote est proposé à tous les PIO qui n'ont pas de pilote : seul celui des LED doit être
// détaché d'altera_gpio.
kernel::of_device_table!(
    OF_TABLE,
    MODULE_OF_TABLE,
    <LedsDriver as platform::Driver>::IdInfo,
    [(of::DeviceId::new(c"altr,pio-1.0"), ())]
);

impl platform::Driver for LedsDriver {
    type IdInfo = ();
    const OF_ID_TABLE: Option<of::IdTable<Self::IdInfo>> = Some(&OF_TABLE);

    fn probe(
        pdev: &platform::Device<Core>,
        _info: Option<&Self::IdInfo>,
    ) -> impl PinInit<Self, Error> {
        pin_init::pin_init_scope(move || {
            let dev = pdev.as_ref();
            let request = pdev.io_request_by_index(0).ok_or(ENODEV)?;

            Ok(try_pin_init!(Self {
                regs <- request.iomap_sized::<{ regs::SIZE }>(),
                _: { show(regs.as_ref().get_ref(), dev, *module_parameters::motif.value())?; },
            }))
        })
    }

    fn unbind(pdev: &platform::Device<Core>, this: Pin<&Self>) {
        // TODO : éteindre toutes les LED avec show(), et signaler une erreur avec dev_err!
        let _ = (pdev, this);
    }
}

/// Affiche `motif` sur les LED (bit n = LED n).
fn show(regs: &Devres<Regs>, dev: &Device<Bound>, motif: u8) -> Result {
    // TODO : obtenir l'accès aux registres avec regs.access(dev), puis écrire le motif dans
    // DATA avec write32, et l'afficher dans dmesg avec dev_info!
    let _ = (regs, dev, motif);
    Err(ENOTSUPP)
}

kernel::module_platform_driver! {
    type: LedsDriver,
    name: "leds",
    authors: ["ENSEA"],
    description: "PIO des LED de la DE10-Nano",
    license: "GPL",
    params: {
        motif: u8 {
            default: 0x55,
            description: "Motif affiché sur les LED",
        },
    },
}
