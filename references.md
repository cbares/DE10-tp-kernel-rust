# Références Rust

Les liens vers le noyau mènent à la version **7.1**, celle des TP : les interfaces Rust du noyau
changent d'une version à l'autre. Le code lui-même est dans `emb/linux-socfpga/rust/kernel/`, et des
exemples dans `emb/linux-socfpga/samples/rust/`.

## Apprendre le langage

| Site | Contenu |
|---|---|
| [The Rust Programming Language](https://doc.rust-lang.org/book/) | le livre de référence |
| [Unsafe Rust](https://doc.rust-lang.org/book/ch20-01-unsafe-rust.html) | chapitre du livre : pointeurs bruts, appels de fonctions C |
| [Rust by Example](https://doc.rust-lang.org/rust-by-example/) | exemples courts, par thème |
| [Rustonomicon](https://doc.rust-lang.org/nomicon/) | `unsafe` en détail |
| [Bibliothèque standard](https://doc.rust-lang.org/std/) | documentation de `std` (programmes clients seulement, pas le noyau) |

## Modules noyau

| Site | Contenu |
|---|---|
| [Crate `kernel`, Linux 7.1](https://rust.docs.kernel.org/7.1/kernel/) | documentation de toutes les interfaces du noyau en Rust |
| [Rust dans le noyau](https://docs.kernel.org/rust/) | documentation officielle (dernière version du noyau) |
| [Règles d'écriture](https://docs.kernel.org/rust/coding-guidelines.html) | dont les commentaires `SAFETY` |
| [Rust for Linux](https://rust-for-linux.com/) | site du projet |

Les éléments utilisés dans les TP :

| Pour | Voir |
|---|---|
| Déclarer un pilote | [`module_platform_driver!`](https://rust.docs.kernel.org/7.1/kernel/macro.module_platform_driver.html), [`platform::Driver`](https://rust.docs.kernel.org/7.1/kernel/platform/trait.Driver.html) |
| Accéder aux registres | [`Devres`](https://rust.docs.kernel.org/7.1/kernel/devres/struct.Devres.html), [`IoMem`](https://rust.docs.kernel.org/7.1/kernel/io/mem/struct.IoMem.html), [`Io`](https://rust.docs.kernel.org/7.1/kernel/io/trait.Io.html) (`read32`, `write32`), [`read_poll_timeout`](https://rust.docs.kernel.org/7.1/kernel/io/poll/fn.read_poll_timeout.html) |
| Mémoire lue par le FPGA | [`Coherent`](https://rust.docs.kernel.org/7.1/kernel/dma/struct.Coherent.html), [`dma_write!`](https://rust.docs.kernel.org/7.1/kernel/macro.dma_write.html) |
| Fichier dans `/dev` | [`MiscDevice`](https://rust.docs.kernel.org/7.1/kernel/miscdevice/trait.MiscDevice.html), [`Kiocb`](https://rust.docs.kernel.org/7.1/kernel/fs/struct.Kiocb.html), [`IovIterDest`](https://rust.docs.kernel.org/7.1/kernel/iov/struct.IovIterDest.html), [`IovIterSource`](https://rust.docs.kernel.org/7.1/kernel/iov/struct.IovIterSource.html) |
| Partage et verrous | [`Arc`](https://rust.docs.kernel.org/7.1/kernel/sync/struct.Arc.html), [`Mutex`](https://rust.docs.kernel.org/7.1/kernel/sync/lock/mutex/type.Mutex.html), [`CondVar`](https://rust.docs.kernel.org/7.1/kernel/sync/struct.CondVar.html) |
| Interruptions | [`ThreadedHandler`](https://rust.docs.kernel.org/7.1/kernel/irq/trait.ThreadedHandler.html), [`ThreadedRegistration`](https://rust.docs.kernel.org/7.1/kernel/irq/struct.ThreadedRegistration.html) |

## Programmes clients

### Appels système avec `libc` (TP1)

`libc` ne fait que déclarer les fonctions C : leur comportement est décrit dans les pages de
manuel (`man 2 mmap`).

| Pour | Déclaration Rust | Comportement |
|---|---|---|
| Tout | [crate `libc`](https://docs.rs/libc/0.2.191/libc/) | [pages de manuel](https://man7.org/linux/man-pages/) |
| `ioctl` | [`libc::ioctl`](https://docs.rs/libc/0.2.191/libc/fn.ioctl.html) | [ioctl(2)](https://man7.org/linux/man-pages/man2/ioctl.2.html) |
| `mmap`, `munmap` | [`libc::mmap`](https://docs.rs/libc/0.2.191/libc/fn.mmap.html), [`libc::munmap`](https://docs.rs/libc/0.2.191/libc/fn.munmap.html) | [mmap(2)](https://man7.org/linux/man-pages/man2/mmap.2.html) |
| `/dev/fb0` | `fb.rs` (fourni) | [interface des framebuffers](https://docs.kernel.org/fb/api.html) |

### Autres moyens de faire `mmap`

`std` n'a pas de `mmap`. À la place de `libc` :

| Bibliothèque | Particularité |
|---|---|
| [`memmap2`](https://docs.rs/memmap2/latest/memmap2/struct.MmapOptions.html) | projection sans `unsafe` ([`MmapRaw`](https://docs.rs/memmap2/latest/memmap2/struct.MmapRaw.html)), `munmap` automatique ; pas d'`ioctl` |
| [`rustix`](https://docs.rs/rustix/latest/rustix/mm/) | renvoie un `Result` ; appelle le noyau sans passer par la libc |
| [`nix`](https://docs.rs/nix/latest/nix/sys/mman/) | renvoie un `Result` ; a aussi des macros pour `ioctl` |

Sans `mmap` du tout : [`FileExt::write_at`](https://doc.rust-lang.org/std/os/unix/fs/trait.FileExt.html)
de `std`, avec un appel système par écriture.

### Bibliothèque standard (TP1 et TP2)

- Erreurs : [`io::Error`](https://doc.rust-lang.org/std/io/struct.Error.html) (`last_os_error`, `other`)
- Fichiers : [`File`](https://doc.rust-lang.org/std/fs/struct.File.html),
  [`Read`](https://doc.rust-lang.org/std/io/trait.Read.html),
  [`Write`](https://doc.rust-lang.org/std/io/trait.Write.html),
  [`Seek`](https://doc.rust-lang.org/std/io/trait.Seek.html)
- Descripteur d'un fichier : [`AsRawFd`](https://doc.rust-lang.org/std/os/fd/trait.AsRawFd.html)
- Pointeurs bruts : [`add`, `cast`, `write_volatile`](https://doc.rust-lang.org/std/primitive.pointer.html)
- Tranches : [`chunks_exact_mut`](https://doc.rust-lang.org/std/primitive.slice.html#method.chunks_exact_mut)
- Libération : [`Drop`](https://doc.rust-lang.org/std/ops/trait.Drop.html)
