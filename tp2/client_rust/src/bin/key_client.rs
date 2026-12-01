//! Programme client de /dev/key et de /dev/vfr : chaque appui change la couleur de l'écran.
//!
//!   KEY0 : couleur suivante     KEY1 : couleur précédente

use std::{
    fs::File,
    io::{self, Read},
};
use tp2_client::{Image, Vfr};

const COLORS: [u32; 5] = [0xff0000, 0x00ff00, 0x0000ff, 0xffffff, 0x000000];

/// Remplit l'écran d'une couleur.
fn show(vfr: &mut Vfr, image: &mut Image, color: u32) -> io::Result<()> {
    image.fill(|_, _| color);
    vfr.write_frame(image)
}

fn main() -> io::Result<()> {
    let mut key = File::open("/dev/key")?;
    let mut vfr = Vfr::open()?;
    let mut image = Image::new()?;
    let mut current = 0;

    // TODO : répéter : afficher la couleur current, lire 2 octets de /dev/key, choisir la suivante.
    let mut event = [0; 2];
    let _ = key.read(&mut event)?;
    current += 1;
    show(&mut vfr, &mut image, COLORS[current])
}
