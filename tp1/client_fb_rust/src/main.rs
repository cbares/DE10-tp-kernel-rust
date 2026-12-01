//! Programme client de /dev/fb0 (LCD de la VEEK-MT2S, pilote altvipfb).
//!
//!   fb_client          affiche une mire
//!   fb_client anim     fait rebondir un carré pendant 10 s

mod fb;

use std::{
    fs::{File, OpenOptions},
    io,
    thread,
    time::Duration,
};

/// L'écran, projeté dans la mémoire du programme.
struct Screen {
    width: usize,  // en pixels
    height: usize, // en pixels
    stride: usize, // octets d'une ligne
    size: usize,   // octets de l'image
    mem: *mut u8,  // l'image affichée
    _file: File,
}

impl Screen {
    /// Ouvre l'écran et projette l'image en mémoire.
    fn open(path: &str) -> io::Result<Self> {
        let file = OpenOptions::new().read(true).write(true).open(path)?;
        let mut var = fb::VarScreenInfo::default();
        let mut fix = fb::FixScreenInfo::default();

        // TODO : lire var (FBIOGET_VSCREENINFO) et fix (FBIOGET_FSCREENINFO) avec libc::ioctl, sur
        // file.as_raw_fd(). Un appel C qui échoue renvoie -1 : renvoyer io::Error::last_os_error().
        // Refuser (io::Error::other) un écran qui n'a pas 32 bits par pixel, ou dont une ligne ou
        // l'image dépasserait smem_len. Projeter enfin l'image avec libc::mmap (MAP_SHARED), qui
        // renvoie MAP_FAILED en cas d'échec. Justifier chaque bloc unsafe par un commentaire SAFETY.
        let _ = (&file, &mut var, &mut fix);
        Err(io::Error::other("Screen::open : à compléter"))
    }

    /// Écrit un pixel (couleur 0xRRGGBB). En dehors de l'écran, ne fait rien.
    fn set(&mut self, x: usize, y: usize, color: u32) {
        // TODO : le pixel (x, y) est à l'octet y * stride + x * 4 de mem. Utiliser write_volatile :
        // le FPGA lit cette mémoire, le compilateur ne doit pas supprimer l'écriture.
        let _ = (x, y, color, self.mem, self.stride);
    }

    /// Remplit un rectangle, coupé aux bords de l'écran.
    fn fill_rect(&mut self, x: usize, y: usize, w: usize, h: usize, color: u32) {
        // TODO
        let _ = (w, h);
        self.set(x, y, color);
    }
}

impl Drop for Screen {
    fn drop(&mut self) {
        // TODO : libérer la projection avec libc::munmap. Quand drop est-elle appelée ?
    }
}

/// Huit barres verticales de couleurs différentes.
fn draw_bars(screen: &mut Screen) {
    // TODO
    screen.fill_rect(0, 0, screen.width, screen.height, 0xff0000);
}

/// Fait rebondir un carré pendant 10 s, à environ 60 images par seconde.
fn animate(screen: &mut Screen) {
    const FRAME: Duration = Duration::from_millis(16);
    // TODO (facultatif) : à chaque image, effacer le carré, le déplacer, le redessiner, puis attendre avec
    // thread::sleep.
    let _ = screen;
    thread::sleep(FRAME);
}

fn main() -> io::Result<()> {
    let mut screen = Screen::open("/dev/fb0")?;
    println!(
        "{}x{}, {} octets par ligne, {} octets",
        screen.width, screen.height, screen.stride, screen.size
    );

    match std::env::args().nth(1).as_deref() {
        Some("anim") => animate(&mut screen),
        _ => draw_bars(&mut screen),
    }
    Ok(())
}
