// SPDX-License-Identifier: GPL-2.0
//! Frame Reader VIP (sortie HDMI ou LCD de ControlPanel) avec un périphérique /dev/vfr.
//!
//! /dev/vfr contient l'image affichée : 4 octets par pixel, x8r8g8b8
//! (B, G, R, X en mémoire). On peut la lire, l'écrire et s'y déplacer avec lseek.
//!
//! Même matériel que vfr_hdmi : un seul des deux modules à la fois.

use core::ffi::c_void;
use kernel::{
    bindings, container_of,
    device::{Bound, Core, Device},
    devres::Devres,
    dma::{Coherent, Device as DmaDevice, DmaMask},
    error::to_result,
    fs::{File, Kiocb},
    io::{mem::IoMem, poll::read_poll_timeout, Io},
    iov::{IovIterDest, IovIterSource},
    miscdevice::{MiscDevice, MiscDeviceOptions, MiscDeviceRegistration},
    new_mutex, of, platform,
    prelude::*,
    sync::{Arc, Mutex},
    time::Delta,
    types::{ForeignOwnable, Opaque},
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

    /// Taille d'une image, en octets.
    fn bytes(self) -> usize {
        self.pixels() * 4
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

// ---------------------------------------------------------------------------
// L'image, partagée entre le pilote et chaque fichier /dev/vfr ouvert
// ---------------------------------------------------------------------------

#[pin_data]
struct Frame {
    size: Size,
    image: Coherent<[u32]>,
    /// Une seule copie à la fois.
    #[pin]
    lock: Mutex<()>,
}

impl Frame {
    fn new(dev: &Device<Bound>) -> Result<Arc<Self>> {
        let size = Size::read(dev)?;
        let image: Coherent<[u32]> = Coherent::zeroed_slice(dev, size.pixels(), GFP_KERNEL)?;
        Arc::pin_init(
            try_pin_init!(Self { size, image, lock <- new_mutex!(()) }),
            GFP_KERNEL,
        )
    }

    /// Zone de l'image à copier : adresse, et longueur limitée à la fin de l'image.
    fn range(&self, pos: i64, len: usize) -> Result<(*mut c_void, usize)> {
        // TODO : convertir pos (usize::try_from), sans dépasser self.size.bytes(). Renvoyer l'adresse de
        // cet octet (self.image.as_mut_ptr(), puis wrapping_add) et le nombre d'octets à copier.
        let _ = (pos, len);
        Err(ENOTSUPP)
    }
}

// ---------------------------------------------------------------------------
// Opérations sur /dev/vfr
// ---------------------------------------------------------------------------

/// Un fichier ouvert. Chaque ouverture garde l'image en vie.
struct VfrFile;

#[vtable]
impl MiscDevice for VfrFile {
    type Ptr = Arc<Frame>;

    fn open(_file: &File, misc: &MiscDeviceRegistration<Self>) -> Result<Arc<Frame>> {
        // SAFETY: le seul miscdevice qui utilise `VfrFile` est le champ `misc` d'un `VfrMisc`.
        // `misc_open()` garde misc_mtx pendant cet appel : le désenregistrement, donc la
        // destruction du `VfrMisc`, ne peut pas avoir lieu.
        let vfr = unsafe { &*container_of!(Opaque::cast_from(misc.as_raw()), VfrMisc, misc) };
        Ok(vfr.frame.clone())
    }

    fn read_iter(mut kiocb: Kiocb<'_, Self::Ptr>, iov: &mut IovIterDest<'_>) -> Result<usize> {
        // TODO : copier l'image vers le programme avec bindings::_copy_to_iter, en gardant le verrou,
        // puis avancer kiocb.ki_pos_mut() du nombre d'octets copiés. 0 = fin de fichier.
        let _ = (&mut kiocb, iov);
        Err(ENOTSUPP)
    }

    fn write_iter(mut kiocb: Kiocb<'_, Self::Ptr>, iov: &mut IovIterSource<'_>) -> Result<usize> {
        // TODO : même principe avec bindings::_copy_from_iter. Renvoyer ENOSPC à la fin de l'image.
        let _ = (&mut kiocb, iov);
        Err(ENOTSUPP)
    }
}

/// Déplacement dans l'image (lseek), de 0 à la taille de l'image.
///
/// # Safety
///
/// `file` doit être un fichier ouvert sur /dev/vfr.
unsafe extern "C" fn llseek(file: *mut bindings::file, offset: i64, whence: i32) -> i64 {
    // SAFETY: le fichier est valide, et `private_data` vient de `into_foreign()` après `open`.
    // Il n'est libéré qu'à la fermeture, après le dernier appel système sur ce fichier.
    let size = unsafe { <Arc<Frame> as ForeignOwnable>::borrow((*file).private_data) }.size;
    // SAFETY: le noyau appelle cette fonction avec un fichier valide.
    unsafe { bindings::fixed_size_llseek(file, offset, whence, size.bytes() as i64) }
}

const OPTIONS: MiscDeviceOptions = MiscDeviceOptions { name: c"vfr" };

/// Les opérations de l'abstraction Rust, complétées par `owner` et `llseek`.
///
/// L'abstraction laisse `owner` vide : `rmmod` serait accepté pendant qu'un programme utilise
/// /dev/vfr, et le noyau exécuterait alors du code déjà déchargé.
struct FileOps(bindings::file_operations);

// SAFETY: la structure n'est jamais modifiée.
unsafe impl Sync for FileOps {}

static FILE_OPS: FileOps = {
    // SAFETY: `into_raw` place dans `fops` un pointeur vers une structure statique.
    let mut ops = unsafe { *OPTIONS.into_raw::<VfrFile>().fops };
    ops.owner = THIS_MODULE.as_ptr();
    ops.llseek = Some(llseek);
    FileOps(ops)
};

/// L'enregistrement de /dev/vfr.
#[pin_data(PinnedDrop)]
struct VfrMisc {
    #[pin]
    misc: Opaque<bindings::miscdevice>,
    frame: Arc<Frame>,
}

// SAFETY: `misc` n'est utilisé que par misc_register() et misc_deregister(), qui peuvent être
// appelées depuis des threads différents.
unsafe impl Send for VfrMisc {}
// SAFETY: aucune méthode ne modifie `misc` à partir d'une référence partagée.
unsafe impl Sync for VfrMisc {}

impl VfrMisc {
    fn register(frame: Arc<Frame>) -> impl PinInit<Self, Error> {
        try_pin_init!(Self {
            // `frame` avant `misc` : /dev/vfr peut être ouvert dès l'enregistrement.
            frame,
            misc <- Opaque::try_ffi_init(|slot: *mut bindings::miscdevice| {
                let mut raw = OPTIONS.into_raw::<VfrFile>();
                raw.fops = &FILE_OPS.0;
                // SAFETY: `slot` est accessible en écriture, et reste en place (épinglé)
                // jusqu'à misc_deregister() dans `drop`.
                unsafe {
                    slot.write(raw);
                    to_result(bindings::misc_register(slot))
                }
            }),
        })
    }
}

#[pinned_drop]
impl PinnedDrop for VfrMisc {
    fn drop(self: Pin<&mut Self>) {
        // SAFETY: un `VfrMisc` construit est toujours enregistré.
        unsafe { bindings::misc_deregister(self.misc.get()) };
    }
}

// ---------------------------------------------------------------------------
// Le pilote
// ---------------------------------------------------------------------------

#[pin_data]
struct VfrDriver {
    // Détruit en premier : plus d'ouverture possible.
    #[pin]
    _misc: VfrMisc,
    #[pin]
    regs: Devres<Regs>,
    // Image lue par le FPGA : doit vivre aussi longtemps que l'affichage.
    _frame: Arc<Frame>,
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

            let frame = Frame::new(dev)?;
            let size = frame.size;
            let address = u32::try_from(frame.image.dma_handle())?;

            // Le démarrage vient en dernier : si une étape échoue avant, le FPGA n'a pas
            // commencé à lire une image qui va être libérée.
            Ok(try_pin_init!(Self {
                regs <- request.iomap_sized::<{ regs::SIZE }>(),
                _misc <- VfrMisc::register(frame.clone()),
                _frame: frame,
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

fn start(regs: &Devres<Regs>, dev: &Device<Bound>, address: u32, size: Size) -> Result {
    // TODO : reprendre le code de l'étape 1.
    let _ = (regs, dev, address, size);
    Err(ENOTSUPP)
}

fn stop(regs: &Devres<Regs>, dev: &Device<Bound>) -> Result {
    // TODO : reprendre le code de l'étape 1.
    let _ = (regs, dev);
    Err(ENOTSUPP)
}

kernel::module_platform_driver! {
    type: VfrDriver,
    name: "vfr_dev",
    authors: ["ENSEA"],
    description: "Frame Reader VIP de ControlPanel, avec /dev/vfr",
    license: "GPL",
}
