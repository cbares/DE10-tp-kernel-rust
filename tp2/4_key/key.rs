// SPDX-License-Identifier: GPL-2.0
//! Boutons KEY0 et KEY1 (design ControlPanel), avec un périphérique /dev/key.
//!
//! Chaque lecture de /dev/key attend un appui, puis donne deux octets : le numéro du bouton
//! ('0' ou '1') et un retour à la ligne.
//!
//! Les registres du PIO sont gérés par altera_gpio, qui transmet une interruption par bouton
//! (nœud tp-keys du device tree). Sur la DE10-Standard, le relâchement compte aussi.

use kernel::{
    bindings, container_of,
    device::{Bound, Core, Device},
    error::to_result,
    fs::{File, Kiocb},
    iov::IovIterDest,
    irq::{Flags, IrqReturn, ThreadedHandler, ThreadedRegistration},
    miscdevice::{MiscDevice, MiscDeviceOptions, MiscDeviceRegistration},
    new_condvar, new_mutex, of, platform,
    prelude::*,
    sync::{Arc, CondVar, Mutex},
    types::Opaque,
};

const KEYS: usize = 2;

// ---------------------------------------------------------------------------
// Les appuis, partagés entre les interruptions et chaque fichier /dev/key ouvert
// ---------------------------------------------------------------------------

struct State {
    /// Appuis pas encore lus, par bouton.
    pending: [u32; KEYS],
    /// Le pilote est retiré : plus aucun appui n'arrivera.
    removed: bool,
}

#[pin_data]
struct Keys {
    #[pin]
    state: Mutex<State>,
    /// Signale un changement de `state`.
    #[pin]
    changed: CondVar,
}

impl Keys {
    fn new() -> Result<Arc<Self>> {
        Arc::pin_init(
            pin_init!(Self {
                state <- new_mutex!(State { pending: [0; KEYS], removed: false }),
                changed <- new_condvar!(),
            }),
            GFP_KERNEL,
        )
    }

    /// Attend un appui, et renvoie le numéro du bouton.
    fn wait(&self) -> Result<u8> {
        // TODO : prendre le verrou, puis répéter :
        //  - si un bouton a un appui en attente, le décompter et renvoyer son numéro ;
        //  - si le pilote est retiré, renvoyer ENODEV ;
        //  - sinon dormir avec self.changed.wait_interruptible(&mut verrou). Elle renvoie true si un
        //    signal (Ctrl-C) est arrivé : renvoyer alors ERESTARTSYS.
        Err(ENOTSUPP)
    }
}

// ---------------------------------------------------------------------------
// Interruptions
// ---------------------------------------------------------------------------

/// Le gestionnaire d'interruption d'un bouton.
struct KeyHandler {
    keys: Arc<Keys>,
    number: usize,
}

impl ThreadedHandler for KeyHandler {
    /// Exécutée dans un thread du noyau, réveillé par l'interruption : elle peut dormir.
    fn handle_threaded(&self, _dev: &Device<Bound>) -> IrqReturn {
        // TODO : compter un appui du bouton self.number (pending.get_mut), puis réveiller les
        // lecteurs avec self.keys.changed.notify_all().
        let _ = (&self.keys, self.number);
        IrqReturn::Handled
    }
}

// ---------------------------------------------------------------------------
// Opérations sur /dev/key
// ---------------------------------------------------------------------------

/// Un fichier ouvert.
struct KeyFile;

#[vtable]
impl MiscDevice for KeyFile {
    type Ptr = Arc<Keys>;

    fn open(_file: &File, misc: &MiscDeviceRegistration<Self>) -> Result<Arc<Keys>> {
        // SAFETY: le seul miscdevice qui utilise `KeyFile` est le champ `misc` d'un `KeyMisc`.
        // `misc_open()` garde misc_mtx pendant cet appel : le désenregistrement, donc la
        // destruction du `KeyMisc`, ne peut pas avoir lieu.
        let key = unsafe { &*container_of!(Opaque::cast_from(misc.as_raw()), KeyMisc, misc) };
        Ok(key.keys.clone())
    }

    fn read_iter(kiocb: Kiocb<'_, Self::Ptr>, iov: &mut IovIterDest<'_>) -> Result<usize> {
        if iov.is_empty() {
            return Ok(0);
        }
        if iov.len() < 2 {
            return Err(EINVAL);
        }
        // TODO : attendre un appui (kiocb.file().wait()), puis copier les deux octets vers le
        // programme avec iov.copy_to_iter. Renvoyer EFAULT si la copie est incomplète, sinon 2.
        let _ = kiocb.file().wait();
        Err(ENOTSUPP)
    }
}

const OPTIONS: MiscDeviceOptions = MiscDeviceOptions { name: c"key" };

/// Les opérations de l'abstraction Rust, complétées par `owner` (voir vfr_dev).
struct FileOps(bindings::file_operations);

// SAFETY: la structure n'est jamais modifiée.
unsafe impl Sync for FileOps {}

static FILE_OPS: FileOps = {
    // SAFETY: `into_raw` place dans `fops` un pointeur vers une structure statique.
    let mut ops = unsafe { *OPTIONS.into_raw::<KeyFile>().fops };
    ops.owner = THIS_MODULE.as_ptr();
    FileOps(ops)
};

/// L'enregistrement de /dev/key.
#[pin_data(PinnedDrop)]
struct KeyMisc {
    #[pin]
    misc: Opaque<bindings::miscdevice>,
    keys: Arc<Keys>,
}

// SAFETY: `misc` n'est utilisé que par misc_register() et misc_deregister(), qui peuvent être
// appelées depuis des threads différents.
unsafe impl Send for KeyMisc {}
// SAFETY: aucune méthode ne modifie `misc` à partir d'une référence partagée.
unsafe impl Sync for KeyMisc {}

impl KeyMisc {
    fn register(keys: Arc<Keys>) -> impl PinInit<Self, Error> {
        try_pin_init!(Self {
            // `keys` avant `misc` : /dev/key peut être ouvert dès l'enregistrement.
            keys,
            misc <- Opaque::try_ffi_init(|slot: *mut bindings::miscdevice| {
                let mut raw = OPTIONS.into_raw::<KeyFile>();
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
impl PinnedDrop for KeyMisc {
    fn drop(self: Pin<&mut Self>) {
        // SAFETY: un `KeyMisc` construit est toujours enregistré.
        unsafe { bindings::misc_deregister(self.misc.get()) };
    }
}

// ---------------------------------------------------------------------------
// Le pilote
// ---------------------------------------------------------------------------

#[pin_data]
struct KeyDriver {
    #[pin]
    _misc: KeyMisc,
    #[pin]
    _irq0: ThreadedRegistration<KeyHandler>,
    #[pin]
    _irq1: ThreadedRegistration<KeyHandler>,
    keys: Arc<Keys>,
}

kernel::of_device_table!(
    OF_TABLE,
    MODULE_OF_TABLE,
    <KeyDriver as platform::Driver>::IdInfo,
    [(of::DeviceId::new(c"ensea,tp-keys"), ())]
);

impl platform::Driver for KeyDriver {
    type IdInfo = ();
    const OF_ID_TABLE: Option<of::IdTable<Self::IdInfo>> = Some(&OF_TABLE);

    fn probe(
        pdev: &platform::Device<Core>,
        _info: Option<&Self::IdInfo>,
    ) -> impl PinInit<Self, Error> {
        pin_init::pin_init_scope(move || {
            let keys = Keys::new()?;
            let key0 = KeyHandler { keys: keys.clone(), number: 0 };
            let key1 = KeyHandler { keys: keys.clone(), number: 1 };

            Ok(try_pin_init!(Self {
                // L'index est le rang dans interrupts-extended.
                _irq0 <- pdev.request_threaded_irq_by_index(
                    Flags::TRIGGER_NONE, 0, c"key0", Ok(key0),
                ),
                _irq1 <- pdev.request_threaded_irq_by_index(
                    Flags::TRIGGER_NONE, 1, c"key1", Ok(key1),
                ),
                _misc <- KeyMisc::register(keys.clone()),
                keys,
            }))
        })
    }

    fn unbind(_pdev: &platform::Device<Core>, this: Pin<&Self>) {
        // Réveille les lecteurs : ils renvoient ENODEV.
        this.keys.state.lock().removed = true;
        this.keys.changed.notify_all();
    }
}

kernel::module_platform_driver! {
    type: KeyDriver,
    name: "key",
    authors: ["ENSEA"],
    description: "Boutons de ControlPanel, avec /dev/key",
    license: "GPL",
}
