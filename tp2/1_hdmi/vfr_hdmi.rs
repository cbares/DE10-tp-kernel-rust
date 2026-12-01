// SPDX-License-Identifier: GPL-2.0
//! Pilote minimal du Frame Reader VIP (sortie HDMI ou LCD du design ControlPanel).

use kernel::{
    device::{Bound, Core, Device},
    devres::Devres,
    dma::{Coherent, Device as DmaDevice, DmaMask},
    io::{mem::IoMem, poll::read_poll_timeout, Io},
    of, platform,
    prelude::*,
    time::Delta,
};

/// Taille de l'écran, en pixels.
#[derive(Clone, Copy)]
struct Size {
    width: usize,
    height: usize,
}

impl Size {
    /// Lit la taille dans le device tree : 1024x768 (DE10-Nano) ou 800x480 (DE10-Standard).
    fn read(dev: &Device<Bound>) -> Result<Self> {
        let node = dev.fwnode().ok_or(ENODEV)?;
        let width: u32 = node.property_read(c"max-width").required_by(dev)?;
        let height: u32 = node.property_read(c"max-height").required_by(dev)?;
        // Le Frame Reader lit des mots de 128 bits, donc 4 pixels.
        if !(4..=4096).contains(&width) || !(1..=4096).contains(&height) || width % 4 != 0 {
            return Err(EINVAL);
        }
        Ok(Self { width: width as usize, height: height as usize })
    }

    fn pixels(self) -> usize {
        self.width * self.height
    }
}

/// Registres du Frame Reader (offsets en octets).
mod regs {
    pub(super) const SIZE: usize = 0x80;
    pub(super) const CONTROL: usize = 0x00;
    pub(super) const STATUS: usize = 0x04;
    pub(super) const FRAME_SELECT: usize = 0x0c;
    pub(super) const BASE: usize = 0x10;
    pub(super) const WORDS: usize = 0x14;
    pub(super) const SAMPLES: usize = 0x18;
    pub(super) const WIDTH: usize = 0x20;
    pub(super) const HEIGHT: usize = 0x24;
    pub(super) const INTERLACED: usize = 0x28;
}

type Regs = IoMem<{ regs::SIZE }>;

#[pin_data]
struct VfrDriver {
    #[pin]
    regs: Devres<Regs>,
    // Image lue par le FPGA : doit vivre aussi longtemps que l'affichage.
    _image: Coherent<[u32]>,
}

kernel::of_device_table!(
    OF_TABLE,
    MODULE_OF_TABLE,
    <VfrDriver as platform::Driver>::IdInfo,
    [
        (of::DeviceId::new(c"altr,vip-frame-reader-9.1"), ()),  // DE10-Nano
        (of::DeviceId::new(c"altr,vip-frame-reader-14.0"), ()), // DE10-Standard
    ]
);

impl platform::Driver for VfrDriver {
    type IdInfo = ();
    const OF_ID_TABLE: Option<of::IdTable<Self::IdInfo>> = Some(&OF_TABLE);

    fn probe(
        pdev: &platform::Device<Core>,
        _info: Option<&Self::IdInfo>,
    ) -> impl PinInit<Self, Error> {
        pin_init::pin_init_scope(move || {
            let dev = pdev.as_ref();
            let request = pdev.io_request_by_index(0).ok_or(ENODEV)?;

            // SAFETY: aucune allocation DMA n'est en cours pour ce périphérique.
            unsafe { pdev.dma_set_mask_and_coherent(DmaMask::new::<32>())? };

            let size = Size::read(dev)?;
            let image: Coherent<[u32]> = Coherent::zeroed_slice(dev, size.pixels(), GFP_KERNEL)?;
            draw_bars(&image, size)?;
            let address = u32::try_from(image.dma_handle())?;

            Ok(try_pin_init!(Self {
                regs <- request.iomap_sized::<{ regs::SIZE }>(),
                _image: image,
                _: { start(regs.as_ref().get_ref(), dev, address, size)?; },
            }))
        })
    }

    fn unbind(pdev: &platform::Device<Core>, this: Pin<&Self>) {
        if stop(&this.regs, pdev.as_ref()).is_err() {
            dev_err!(pdev, "le Frame Reader ne s'est pas arrêté\n");
        }
    }
}

/// Huit barres verticales, au format x8r8g8b8.
fn draw_bars(image: &Coherent<[u32]>, size: Size) -> Result {
    // TODO : dessiner huit barres verticales. kernel::dma_write!(image, [i]?, couleur) écrit le
    // pixel i ; les pixels sont rangés ligne par ligne, en x8r8g8b8.
    let _ = (image, size);
    Ok(())
}

fn start(regs: &Devres<Regs>, dev: &Device<Bound>, address: u32, size: Size) -> Result {
    // TODO : arrêter le Frame Reader, programmer la banque 0 (adresse et dimensions de l'image),
    // sélectionner cette banque, puis démarrer (bit GO de CONTROL). Afficher l'adresse dans dmesg.
    // WORDS compte des mots de 128 bits, SAMPLES des pixels ; INTERLACED vaut 3 (progressif).
    let _ = (regs, dev, address, size);
    Err(ENOTSUPP)
}

fn stop(regs: &Devres<Regs>, dev: &Device<Bound>) -> Result {
    // TODO : effacer GO, puis attendre avec read_poll_timeout que le FPGA ait fini de lire l'image
    // (STATUS, bit 0 à 0).
    let _ = (regs, dev);
    Err(ENOTSUPP)
}

kernel::module_platform_driver! {
    type: VfrDriver,
    name: "vfr_hdmi",
    authors: ["ENSEA"],
    description: "Frame Reader VIP de ControlPanel",
    license: "GPL",
}
