// SPDX-License-Identifier: GPL-2.0
//! Frame Reader VIP (sortie HDMI ou LCD de ControlPanel), /dev/vfr avec double tampon.
//!
//! Un pixel fait 4 octets, x8r8g8b8 (B, G, R, X en mémoire).
//! - write() remplit l'image cachée. Écrire son dernier octet l'affiche : le pilote échange
//!   les deux banques, attend la fin de l'image en cours, et revient à la position 0. On peut
//!   donc écrire des images à la suite, au plus 60 par seconde, sans déchirement.
//! - read() lit l'image affichée.
//! - Après un échange, l'image cachée contient l'avant-dernière image affichée.
//!
//! Même matériel que vfr_hdmi et vfr_dev : un seul de ces modules à la fois.

use core::ffi::c_void;
use kernel::{
    bindings, container_of,
    device::{Bound, Core, Device},
    devres::Devres,
    dma::{Coherent, Device as DmaDevice, DmaMask},
    error::to_result,
    fs::{File, Kiocb},
    io::{
        mem::{IoMem, IoRequest},
        poll::read_poll_timeout,
        Io,
    },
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
    pub(super) const INTERRUPT: usize = 0x08;
    pub(super) const FRAME_SELECT: usize = 0x0c;

    // Registres d'une banque, à partir de `BANKS[n]`.
    pub(super) const BANKS: [usize; 2] = [0x10, 0x2c];
    pub(super) const BASE: usize = 0x00;
    pub(super) const WORDS: usize = 0x04;
    pub(super) const SAMPLES: usize = 0x08;
    pub(super) const WIDTH: usize = 0x10;
    pub(super) const HEIGHT: usize = 0x14;
    pub(super) const INTERLACED: usize = 0x18;

    pub(super) const CONTROL_GO: u32 = 1 << 0;
    /// Mémorise la fin de chaque image dans `INTERRUPT` (la ligne d'interruption elle-même
    /// n'est pas reliée au HPS dans ControlPanel).
    pub(super) const CONTROL_IRQ: u32 = 1 << 1;
    pub(super) const STATUS_RUNNING: u32 = 1 << 0;
    pub(super) const INTERRUPT_FRAME: u32 = 1 << 1;
}

type Regs = IoMem<{ regs::SIZE }>;

// ---------------------------------------------------------------------------
// Les deux images, partagées entre le pilote et chaque fichier /dev/vfr ouvert
// ---------------------------------------------------------------------------

#[pin_data]
struct Screen {
    #[pin]
    regs: Devres<Regs>,
    size: Size,
    images: [Coherent<[u32]>; 2],
    /// Numéro de la banque affichée. Le verrou protège aussi les copies et les échanges.
    #[pin]
    front: Mutex<usize>,
}

impl Screen {
    fn new(dev: &Device<Bound>, request: IoRequest<'_>) -> Result<Arc<Self>> {
        let size = Size::read(dev)?;
        let images = [
            Coherent::zeroed_slice(dev, size.pixels(), GFP_KERNEL)?,
            Coherent::zeroed_slice(dev, size.pixels(), GFP_KERNEL)?,
        ];
        Arc::pin_init(
            try_pin_init!(Self {
                regs <- request.iomap_sized::<{ regs::SIZE }>(),
                size,
                images,
                front <- new_mutex!(0),
            }),
            GFP_KERNEL,
        )
    }

    /// Zone d'une image à copier : adresse, et longueur limitée à la fin de l'image.
    fn range(&self, bank: usize, pos: i64, len: usize) -> Result<(*mut c_void, usize)> {
        // TODO : reprendre l'étape 2, avec l'image self.images.get(bank).
        let _ = (bank, pos, len);
        Err(ENOTSUPP)
    }

    /// Lit ou écrit des registres depuis un appel système. Échoue si le matériel a été retiré.
    /// `f` ne doit pas dormir (section RCU).
    fn with_regs<R>(&self, f: impl FnOnce(&Regs) -> R) -> Result<R> {
        self.regs.try_access_with(f).ok_or(ENODEV)
    }

    /// Affiche la banque cachée, et revient quand le FPGA ne lit plus l'ancienne.
    fn flip(&self, front: &mut usize) -> Result {
        // TODO : choisir l'autre banque (FRAME_SELECT), effacer INTERRUPT_FRAME dans INTERRUPT (écrire
        // 1 efface), puis attendre la prochaine fin d'image. Pourquoi dans cet ordre ?
        // Accéder aux registres avec self.with_regs(|io| ...). Mettre à jour *front, sauf en cas d'erreur.
        let _ = front;
        Err(ENOTSUPP)
    }
}

// ---------------------------------------------------------------------------
// Opérations sur /dev/vfr
// ---------------------------------------------------------------------------

/// Un fichier ouvert. Chaque ouverture garde les images en vie.
struct VfrFile;

#[vtable]
impl MiscDevice for VfrFile {
    type Ptr = Arc<Screen>;

    fn open(_file: &File, misc: &MiscDeviceRegistration<Self>) -> Result<Arc<Screen>> {
        // SAFETY: le seul miscdevice qui utilise `VfrFile` est le champ `misc` d'un `VfrMisc`.
        // `misc_open()` garde misc_mtx pendant cet appel : le désenregistrement, donc la
        // destruction du `VfrMisc`, ne peut pas avoir lieu.
        let vfr = unsafe { &*container_of!(Opaque::cast_from(misc.as_raw()), VfrMisc, misc) };
        Ok(vfr.screen.clone())
    }

    fn read_iter(mut kiocb: Kiocb<'_, Self::Ptr>, iov: &mut IovIterDest<'_>) -> Result<usize> {
        // TODO : reprendre l'étape 2, pour lire l'image affichée.
        let _ = (&mut kiocb, iov);
        Err(ENOTSUPP)
    }

    fn write_iter(mut kiocb: Kiocb<'_, Self::Ptr>, iov: &mut IovIterSource<'_>) -> Result<usize> {
        // TODO : reprendre l'étape 2, pour écrire dans l'image cachée. Après le dernier octet, échanger
        // les banques avec flip() et revenir à la position 0. Combien de temps garder le verrou ?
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
    let size = unsafe { <Arc<Screen> as ForeignOwnable>::borrow((*file).private_data) }.size;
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
    screen: Arc<Screen>,
}

// SAFETY: `misc` n'est utilisé que par misc_register() et misc_deregister(), qui peuvent être
// appelées depuis des threads différents.
unsafe impl Send for VfrMisc {}
// SAFETY: aucune méthode ne modifie `misc` à partir d'une référence partagée.
unsafe impl Sync for VfrMisc {}

impl VfrMisc {
    fn register(screen: Arc<Screen>) -> impl PinInit<Self, Error> {
        try_pin_init!(Self {
            // `screen` avant `misc` : /dev/vfr peut être ouvert dès l'enregistrement.
            screen,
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
    // Images lues par le FPGA : doivent vivre aussi longtemps que l'affichage.
    screen: Arc<Screen>,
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

            let screen = Screen::new(dev, request)?;

            // Le démarrage vient en dernier : si une étape échoue avant, le FPGA n'a pas
            // commencé à lire des images qui vont être libérées.
            Ok(try_pin_init!(Self {
                _misc <- VfrMisc::register(screen.clone()),
                screen,
                _: { start(screen, dev)?; },
            }))
        })
    }

    fn unbind(pdev: &platform::Device<Core>, this: Pin<&Self>) {
        if stop(&this.screen, pdev.as_ref()).is_err() {
            dev_err!(pdev, "le Frame Reader ne s'est pas arrêté\n");
        }
    }
}

fn start(screen: &Screen, dev: &Device<Bound>) -> Result {
    // TODO : reprendre l'étape 1, en programmant les deux banques (regs::BANKS, try_write32).
    // Démarrer avec CONTROL_GO et CONTROL_IRQ.
    let _ = (screen, dev);
    Err(ENOTSUPP)
}

fn stop(screen: &Screen, dev: &Device<Bound>) -> Result {
    // TODO : reprendre l'étape 1.
    let _ = (screen, dev);
    Err(ENOTSUPP)
}

kernel::module_platform_driver! {
    type: VfrDriver,
    name: "vfr_flip",
    authors: ["ENSEA"],
    description: "Frame Reader VIP de ControlPanel, /dev/vfr en double tampon",
    license: "GPL",
}
